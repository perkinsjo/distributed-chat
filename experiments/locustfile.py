import os
import time
import uuid

from locust import FastHttpUser, task, between


def uuid7():
    ms = int(time.time() * 1000)
    b = bytearray(ms.to_bytes(6, "big") + os.urandom(10))
    b[6] = (b[6] & 0x0F) | 0x70
    b[8] = (b[8] & 0x3F) | 0x80
    return str(uuid.UUID(bytes=bytes(b)))


class ChatUser(FastHttpUser):
    wait_time = between(0.1, 0.5)

    def on_start(self):
        self.user = f"load-{uuid.uuid4().hex[:12]}"
        self.headers = {"X-User-ID": self.user, "Content-Type": "application/json"}
        self.room_id = uuid7()
        self.client.post(
            "/rooms",
            json={"id": self.room_id, "name": f"room-{self.user}"},
            headers=self.headers,
            name="POST /rooms",
        )

    @task(5)
    def send_message(self):
        self.client.post(
            f"/rooms/{self.room_id}/messages",
            json={"id": uuid7(), "body": f"hello from {self.user}"},
            headers=self.headers,
            name="POST /rooms/{id}/messages",
        )

    @task(4)
    def read_messages(self):
        self.client.get(
            f"/rooms/{self.room_id}/messages?limit=20",
            headers=self.headers,
            name="GET /rooms/{id}/messages",
        )

    @task(1)
    def list_rooms(self):
        self.client.get(
            "/rooms?subscribed=true&limit=20",
            headers=self.headers,
            name="GET /rooms?subscribed=true",
        )