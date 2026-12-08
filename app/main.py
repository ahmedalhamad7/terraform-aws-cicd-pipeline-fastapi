from fastapi import FastAPI, Query

app = FastAPI(title="Pipeline Demo", version="1.0.0")


def calculate_total(price: int, quantity: int) -> int:
    return price * quantity


@app.get("/health")
def health():
    return {"status": "healthy"}


@app.get("/total")
def total(price: int = Query(ge=0), quantity: int = Query(ge=1)):
    return {"total": calculate_total(price, quantity)}
