import asyncio
import os


async def main():
  print("scheduler-service started")
  while True:
    await asyncio.sleep(60)


if __name__ == "__main__":
  asyncio.run(main())
