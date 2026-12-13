import pytest
from fastapi.testclient import TestClient

from app.config import ConfigError, load_settings
from app.main import create_app
from app.security import check_password

GOOD_KEY = "x" * 40


@pytest.fixture
def client(tmp_path, monkeypatch):
    monkeypatch.setenv("SECRET_KEY", GOOD_KEY)
    monkeypatch.setenv("DB_URL", "sqlite://")
    monkeypatch.setenv("STORAGE_BACKEND", "local")
    monkeypatch.setenv("BUCKET", str(tmp_path / "uploads"))
    monkeypatch.setenv("APP_OWNER", "Test Student 123")
    with TestClient(create_app()) as c:
        yield c


def test_health_and_ready(client):
    assert client.get("/healthz").json() == {"status": "ok"}
    r = client.get("/readyz")
    assert r.status_code == 200
    assert r.json()["checks"] == {"db": True, "storage": True}


def test_home_and_info_show_owner(client):
    assert "Test Student 123" in client.get("/").text
    info = client.get("/info").json()
    assert info["owner"] == "Test Student 123"
    assert info["db_engine"] == "sqlite"


def test_jobs_crud(client):
    r = client.post("/api/jobs", json={"title": "Lab 1", "description": "docker"})
    assert r.status_code == 201
    assert r.json()["pages"] == 1
    assert r.json()["status"] == "queued"
    job_id = r.json()["id"]
    assert client.get(f"/api/jobs/{job_id}").json()["title"] == "Lab 1"
    r = client.put(f"/api/jobs/{job_id}", json={"title": "Lab 1 v2", "pages": 3, "status": "printing"})
    assert r.json()["title"] == "Lab 1 v2"
    assert r.json()["status"] == "printing"
    assert len(client.get("/api/jobs").json()) == 1
    assert client.delete(f"/api/jobs/{job_id}").status_code == 204
    assert client.get(f"/api/jobs/{job_id}").status_code == 404


def test_attachment_roundtrip(client):
    job_id = client.post("/api/jobs", json={"title": "with file"}).json()["id"]
    r = client.post(f"/api/jobs/{job_id}/attachment", files={"file": ("a.txt", b"hello", "text/plain")})
    assert r.json()["attachment_name"] == "a.txt"
    assert client.get(f"/api/jobs/{job_id}/attachment").content == b"hello"


def test_metrics(client):
    client.post("/api/jobs", json={"title": "m"})
    body = client.get("/metrics").text
    assert "http_requests_total" in body
    assert "print_jobs_total 1.0" in body
    assert "db_up 1.0" in body


def test_password_checker(client):
    weak = client.post("/api/admin/check-password", json={"password": "password"}).json()
    assert weak["ok"] is False
    assert weak["rules"]["not_common"] is False
    assert check_password("Str0ng!Passw0rd#2026")["ok"] is True
    assert check_password("Short1!", min_length=12)["rules"]["min_length"] is False


def test_secret_key_required(monkeypatch):
    monkeypatch.setenv("DB_URL", "sqlite://")
    monkeypatch.setenv("SECRET_KEY", "too-short")
    with pytest.raises(ConfigError):
        load_settings()


def test_secrets_from_files(tmp_path, monkeypatch):
    (tmp_path / "key").write_text(GOOD_KEY + "\n")
    (tmp_path / "pw").write_text("p@ss/word")
    monkeypatch.delenv("SECRET_KEY", raising=False)
    monkeypatch.setenv("SECRET_KEY_FILE", str(tmp_path / "key"))
    monkeypatch.setenv("DB_PASSWORD_FILE", str(tmp_path / "pw"))
    monkeypatch.setenv("DB_URL", "postgresql+psycopg://app_rw:${DB_PASSWORD}@db:5432/campus")
    s = load_settings()
    assert s.secret_key == GOOD_KEY
    assert s.db_url == "postgresql+psycopg://app_rw:p%40ss%2Fword@db:5432/campus"
    assert s.db_engine == "postgresql"


def test_job_validation(client):
    assert client.post("/api/jobs", json={"title": "x", "status": "lost"}).status_code == 422
    assert client.post("/api/jobs", json={"title": "x", "pages": 0}).status_code == 422


def test_password_symbol_optional():
    ok = "CorrectHorse2026Battery"
    assert check_password(ok, min_length=15, require_symbol=False)["ok"] is True
    assert check_password(ok, min_length=15, require_symbol=True)["ok"] is False
    assert check_password("Abcdefghij1234", min_length=15, require_symbol=False)["ok"] is False
    assert check_password("Abcdefghij12345", min_length=15, require_symbol=False)["ok"] is True


def test_password_policy_from_env(tmp_path, monkeypatch):
    monkeypatch.setenv("SECRET_KEY", GOOD_KEY)
    monkeypatch.setenv("DB_URL", "sqlite://")
    monkeypatch.setenv("STORAGE_BACKEND", "local")
    monkeypatch.setenv("BUCKET", str(tmp_path / "uploads"))
    monkeypatch.setenv("AUTH_POLICY_MIN_LENGTH", "15")
    monkeypatch.setenv("AUTH_POLICY_REQUIRE_SYMBOL", "false")
    with TestClient(create_app()) as c:
        r = c.post("/api/admin/check-password", json={"password": "CorrectHorse2026Battery"})
        assert r.json()["ok"] is True
        r = c.post("/api/admin/check-password", json={"password": "Abcdefghij1234"})
        assert r.json()["ok"] is False
