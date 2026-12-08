import pytest
from fastapi.testclient import TestClient

from app.main import app, calculate_total

client = TestClient(app)


@pytest.mark.parametrize("price,quantity,expected", [(10, 3, 30), (0, 2, 0)])
def test_calculation(price, quantity, expected):
    assert calculate_total(price, quantity) == expected


def test_health():
    assert client.get("/health").json() == {"status": "healthy"}


def test_total():
    response = client.get("/total?price=10&quantity=3")
    assert response.status_code == 200
    assert response.json() == {"total": 30}


@pytest.mark.parametrize("query", ["price=-1&quantity=2", "price=1&quantity=0", "price=x&quantity=2"])
def test_validation(query):
    assert client.get(f"/total?{query}").status_code == 422
