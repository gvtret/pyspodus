import os
from fastapi import FastAPI, WebSocket
from pydantic import BaseModel

app = FastAPI(title="SPODES API Gateway")


@app.get("/health")
async def health():
  return {"status": "ok", "service": "api-gateway-service"}


@app.websocket("/ws")
async def websocket_endpoint(websocket: WebSocket):
  await websocket.accept()
  await websocket.send_json({"type": "event", "payload": {"message": "connected"}})
  await websocket.close()
