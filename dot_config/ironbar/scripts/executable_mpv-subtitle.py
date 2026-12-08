#!/usr/bin/env python3

import html
import json
import selectors
import socket
import time

from wcwidth import wcswidth, wcwidth

# ============================================================
# Configuration
# ============================================================

SOCKET_PATH = "/tmp/mpv.sock"

MAX_LENGTH = 16

INITIAL_DELAY = 0.8
SCROLL_INTERVAL = 0.10

RECONNECT_INTERVAL = 1.0
BUFFER_SIZE = 4096
MAX_BUFFER_SIZE = 1024 * 1024

INFINITY = float("inf")


# ============================================================
# Subtitle Marquee
# ============================================================


class Marquee:
    def __init__(self, width: int) -> None:
        self.width = width

        self.text = ""
        self.position = 0

        self.next_update = INFINITY

    @staticmethod
    def normalize(text: str) -> str:
        return " ".join(text.split())

    @staticmethod
    def char_width(char: str) -> int:
        return max(0, wcwidth(char))

    def text_width(self, text: str) -> int:
        width = wcswidth(text)

        if width < 0:
            return sum(self.char_width(c) for c in text)

        return width

    def window(self) -> str:
        """取得目前滑動視窗內的字幕。"""

        result: list[str] = []
        width = 0

        for char in self.text[self.position :]:
            char_width = self.char_width(char)

            if width + char_width > self.width:
                break

            result.append(char)
            width += char_width

        return "".join(result)

    def set_text(self, text: str) -> str:
        """設定新字幕並重置滾動狀態。"""

        self.text = self.normalize(text)
        self.position = 0
        self.next_update = INFINITY

        if not self.text:
            return ""

        if self.text_width(self.text) > self.width:
            self.next_update = time.monotonic() + INITIAL_DELAY

        return self.window()

    def timeout(self) -> float | None:
        """計算 selector 等待時間。"""

        if self.next_update == INFINITY:
            return None

        return max(
            0.0,
            self.next_update - time.monotonic(),
        )

    def update(self) -> str | None:
        """更新字幕滾動位置。"""

        now = time.monotonic()

        if now < self.next_update:
            return None

        if not self.text:
            self.next_update = INFINITY
            return None

        remaining = self.text[self.position :]

        # 最後一段字幕已完整顯示。
        if self.text_width(remaining) <= self.width:
            self.next_update = INFINITY
            return None

        # 根據移出的字元寬度調整間隔。
        char = self.text[self.position]
        step_width = max(1, self.char_width(char))

        self.position += 1

        # 避免將組合字元留在視窗開頭。
        while (
            self.position < len(self.text)
            and self.char_width(self.text[self.position]) == 0
        ):
            self.position += 1

        frame = self.window()

        remaining = self.text[self.position :]

        if self.text_width(remaining) <= self.width:
            # 滾動完成後保持最後畫面。
            self.next_update = INFINITY
        else:
            self.next_update = now + SCROLL_INTERVAL * step_width

        return frame

    def clear(self) -> str:
        """清除字幕與滾動狀態。"""

        self.text = ""
        self.position = 0
        self.next_update = INFINITY

        return ""


# ============================================================
# Ironbar Output
# ============================================================


class SubtitleOutput:
    def __init__(self, width: int) -> None:
        self.width = width
        self.last_output: str | None = None

    def write(self, text: str = "") -> None:
        """輸出字幕並補齊顯示寬度。"""

        if text:
            width = wcswidth(text)

            if width < 0:
                width = sum(max(0, wcwidth(c)) for c in text)

            padding = max(0, self.width - width)

            # Non-breaking space，避免空白被移除。
            text += "\u00a0" * padding

            # 避免 Pango Markup 解析錯誤。
            text = html.escape(text, quote=False)

        # 避免重複更新 Ironbar。
        if text == self.last_output:
            return

        self.last_output = text

        print(text, flush=True)


# ============================================================
# MPV IPC
# ============================================================


def connect_mpv() -> socket.socket:
    """連線至 MPV Unix Domain Socket。"""

    sock = socket.socket(
        socket.AF_UNIX,
        socket.SOCK_STREAM,
    )

    try:
        sock.settimeout(2.0)
        sock.connect(SOCKET_PATH)

        command = {
            "command": [
                "observe_property",
                1,
                "sub-text",
            ]
        }

        message = json.dumps(command) + "\n"

        sock.sendall(message.encode("utf-8"))

        sock.setblocking(False)

        return sock

    except BaseException:
        sock.close()
        raise


# ============================================================
# Main
# ============================================================


def main() -> None:
    selector = selectors.DefaultSelector()

    marquee = Marquee(MAX_LENGTH)
    output = SubtitleOutput(MAX_LENGTH)

    sock: socket.socket | None = None

    buffer = b""
    subtitle: str | None = None

    def disconnect() -> None:
        nonlocal sock
        nonlocal buffer
        nonlocal subtitle

        if sock is not None:
            try:
                selector.unregister(sock)
            except (KeyError, ValueError):
                pass

            sock.close()
            sock = None

        buffer = b""
        subtitle = None

        output.write(marquee.clear())

    output.write()

    try:
        while True:
            # ------------------------------------------------
            # Connect to MPV
            # ------------------------------------------------

            if sock is None:
                try:
                    sock = connect_mpv()

                    selector.register(
                        sock,
                        selectors.EVENT_READ,
                    )

                    buffer = b""
                    subtitle = None

                except OSError:
                    disconnect()
                    time.sleep(RECONNECT_INTERVAL)
                    continue

            # ------------------------------------------------
            # Wait for IPC event or marquee timer
            # ------------------------------------------------

            try:
                events = selector.select(marquee.timeout())

                # --------------------------------------------
                # Process MPV IPC events
                # --------------------------------------------

                for key, _ in events:
                    current_sock = key.fileobj

                    if not isinstance(
                        current_sock,
                        socket.socket,
                    ):
                        continue

                    try:
                        data = current_sock.recv(BUFFER_SIZE)

                    except BlockingIOError:
                        continue

                    if not data:
                        raise ConnectionError("MPV socket disconnected")

                    # 保留 bytes，避免 UTF-8 字元被截斷。
                    buffer += data

                    while b"\n" in buffer:
                        line, buffer = buffer.split(
                            b"\n",
                            1,
                        )

                        if not line:
                            continue

                        try:
                            message = json.loads(line)

                        except (
                            json.JSONDecodeError,
                            UnicodeError,
                        ):
                            continue

                        if not isinstance(message, dict):
                            continue

                        if message.get("event") != "property-change":
                            continue

                        if message.get("name") != "sub-text":
                            continue

                        data = message.get("data")

                        new_subtitle = data if isinstance(data, str) else ""

                        new_subtitle = marquee.normalize(new_subtitle)

                        if new_subtitle == subtitle:
                            continue

                        subtitle = new_subtitle

                        output.write(marquee.set_text(subtitle))

                    if len(buffer) > MAX_BUFFER_SIZE:
                        raise ConnectionError("IPC buffer overflow")

                # --------------------------------------------
                # Update marquee
                # --------------------------------------------

                # 優先處理 IPC，避免新字幕出現時
                # 仍然輸出舊字幕的滾動畫面。
                frame = marquee.update()

                if frame is not None:
                    output.write(frame)

            except OSError:
                disconnect()
                time.sleep(RECONNECT_INTERVAL)

    except KeyboardInterrupt:
        pass

    finally:
        disconnect()
        selector.close()


if __name__ == "__main__":
    main()
