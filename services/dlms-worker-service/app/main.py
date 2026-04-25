import asyncio
from contextlib import asynccontextmanager
from fastapi import FastAPI


async def _worker():
    while True:
        await asyncio.sleep(60)


@asynccontextmanager
async def lifespan(app: FastAPI):
    task = asyncio.create_task(_worker())
    yield
    task.cancel()
    try:
        await task
    except asyncio.CancelledError:
        pass


app = FastAPI(title="SPODES DLMS Worker Service", lifespan=lifespan)


@app.get("/health")
async def health():
    return {"status": "ok", "service": "dlms-worker-service"}
