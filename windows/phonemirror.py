"""
PhoneMirror viewer - shows your iPhone's screen in a window on your PC over USB.

How it works
  The PhoneMirror iPhone app's broadcast extension serves JPEG frames on port 7878
  of the phone. This program asks Apple's USB multiplexer (the "Apple Mobile Device
  Service" that comes with iTunes / the Apple Devices app on Windows, or usbmuxd on
  macOS/Linux) to open a tunnel to that port over the cable, then draws the frames.

Keys
  F11 / double-click   fullscreen on/off      Esc   leave fullscreen
  T                    always-on-top on/off   S     save a screenshot
"""

import io
import os
import plistlib
import queue
import socket
import struct
import sys
import threading
import time

from PIL import Image, ImageTk
import tkinter as tk

PHONE_PORT = 7878
WINDOWS_USBMUX = ("127.0.0.1", 27015)
UNIX_USBMUX = "/var/run/usbmuxd"
MAX_FRAME = 32 * 1024 * 1024


# --------------------------------------------------------------------------- usbmux

class UsbmuxError(Exception):
    pass


def _usbmux_socket():
    addr = os.environ.get("PHONEMIRROR_USBMUX")  # for testing: "host:port" or a unix path
    if addr and ":" in addr:
        host, port = addr.rsplit(":", 1)
        return socket.create_connection((host, int(port)), timeout=3)
    if addr:
        s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        s.settimeout(3)
        s.connect(addr)
        return s
    if sys.platform == "win32":
        try:
            return socket.create_connection(WINDOWS_USBMUX, timeout=3)
        except OSError:
            raise UsbmuxError(
                "Apple Mobile Device Service isn't running.\n"
                "Install the 'Apple Devices' app (Microsoft Store) or iTunes, then try again.")
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(3)
    try:
        s.connect(UNIX_USBMUX)
    except OSError:
        raise UsbmuxError("usbmuxd isn't running (install libimobiledevice / usbmuxd).")
    return s


def _recv_exact(sock, n):
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("connection closed")
        buf += chunk
    return bytes(buf)


_tag = 0


def _usbmux_request(sock, message):
    global _tag
    _tag += 1
    message = dict(message, ClientVersionString="PhoneMirror", ProgName="PhoneMirror")
    payload = plistlib.dumps(message)
    # header: total length, version 1 (plist), message type 8 (plist), tag
    sock.sendall(struct.pack("<IIII", 16 + len(payload), 1, 8, _tag) + payload)
    length, _version, _mtype, _rtag = struct.unpack("<IIII", _recv_exact(sock, 16))
    return plistlib.loads(_recv_exact(sock, length - 16))


def list_usb_devices():
    sock = _usbmux_socket()
    try:
        reply = _usbmux_request(sock, {"MessageType": "ListDevices"})
    finally:
        sock.close()
    devices = []
    for entry in reply.get("DeviceList", []):
        props = entry.get("Properties", {})
        if props.get("ConnectionType", "USB") == "USB":
            devices.append((entry.get("DeviceID", props.get("DeviceID")), props))
    return devices


def connect_to_phone(device_id, port=PHONE_PORT):
    sock = _usbmux_socket()
    swapped = ((port & 0xFF) << 8) | (port >> 8)  # usbmux wants the port in network order
    reply = _usbmux_request(sock, {"MessageType": "Connect", "DeviceID": device_id,
                                   "PortNumber": swapped})
    if reply.get("Number", 1) != 0:
        sock.close()
        return None  # nothing listening -> broadcast not started
    sock.settimeout(None)
    return sock


# --------------------------------------------------------------------------- receiver

class Receiver(threading.Thread):
    """Background thread: finds the phone, receives JPEG frames, decodes + scales them."""

    def __init__(self, on_status):
        super().__init__(daemon=True)
        self.on_status = on_status
        self.frames = queue.Queue(maxsize=1)  # only ever keep the newest frame
        self.target_size = (400, 860)
        self.stop_flag = False
        self.frame_count = 0
        self.last_image = None

    def run(self):
        last_status = None

        def status(text):
            nonlocal last_status
            if text != last_status:
                last_status = text
                self.on_status(text)

        while not self.stop_flag:
            try:
                devices = list_usb_devices()
                if not devices:
                    status("Plug your iPhone into this PC with a USB cable.\n"
                           "(Unlock it and tap Trust if it asks.)")
                    time.sleep(1)
                    continue
                sock = None
                for device_id, _props in devices:
                    sock = connect_to_phone(device_id)
                    if sock:
                        break
                if not sock:
                    status("iPhone found.\n\nOn the phone, open PhoneMirror,\ntap the round button, pick PhoneMirror\n"
                           "and tap Start Broadcast.")
                    time.sleep(1)
                    continue
                status("Connected - waiting for the first frame...")
                self._stream(sock, status)
                status("Broadcast stopped. Start it again on the iPhone.")
            except UsbmuxError as e:
                status(str(e))
                time.sleep(2)
            except (OSError, ConnectionError, ValueError, plistlib.InvalidFileException):
                time.sleep(1)

    def _stream(self, sock, status):
        try:
            while not self.stop_flag:
                (length,) = struct.unpack(">I", _recv_exact(sock, 4))
                if length == 0 or length > MAX_FRAME:
                    raise ValueError("bad frame length")
                data = _recv_exact(sock, length)
                try:
                    img = Image.open(io.BytesIO(data))
                    img.load()
                except Exception:
                    continue
                self.last_image = img
                self.frame_count += 1
                status("")
                self._publish(img)
        finally:
            sock.close()

    def rescale_last(self):
        if self.last_image is not None:
            self._publish(self.last_image)

    def _publish(self, img):
        w, h = self.target_size
        scale = min(w / img.width, h / img.height)
        size = (max(1, int(img.width * scale)), max(1, int(img.height * scale)))
        if size != img.size:
            img = img.resize(size, Image.BILINEAR)
        try:
            self.frames.get_nowait()
        except queue.Empty:
            pass
        self.frames.put(img)


# --------------------------------------------------------------------------- window

class Viewer:
    def __init__(self):
        self.root = tk.Tk()
        self.root.title("PhoneMirror")
        self.root.configure(bg="black")
        self.root.geometry("420x880")
        self.root.minsize(200, 200)
        icon = os.path.join(getattr(sys, "_MEIPASS", os.path.dirname(os.path.abspath(__file__))), "icon.ico")
        if sys.platform == "win32" and os.path.exists(icon):
            try:
                self.root.iconbitmap(icon)
            except tk.TclError:
                pass

        self.canvas = tk.Canvas(self.root, bg="black", highlightthickness=0)
        self.canvas.pack(fill="both", expand=True)
        self.image_item = self.canvas.create_image(0, 0, anchor="center")
        self.text_item = self.canvas.create_text(0, 0, anchor="center", fill="#d0d6e0",
                                                 font=("Segoe UI", 12), justify="center",
                                                 text="Starting...")
        self.photo = None
        self.status_text = "Starting..."
        self.fullscreen = False
        self.on_top = False
        self.fps_count = 0
        self.fps_time = time.time()

        self.receiver = Receiver(self._set_status)
        self.receiver.start()

        self.canvas.bind("<Configure>", self._on_resize)
        self.root.bind("<F11>", lambda e: self._toggle_fullscreen())
        self.canvas.bind("<Double-Button-1>", lambda e: self._toggle_fullscreen())
        self.root.bind("<Escape>", lambda e: self._set_fullscreen(False))
        self.root.bind("<KeyPress-t>", lambda e: self._toggle_on_top())
        self.root.bind("<KeyPress-s>", lambda e: self._save_screenshot())
        self.root.protocol("WM_DELETE_WINDOW", self._close)
        self.root.after(10, self._tick)

    def _set_status(self, text):
        self.status_text = text  # read by the UI thread in _tick

    def _on_resize(self, event):
        self.receiver.target_size = (max(1, event.width), max(1, event.height))
        self.canvas.coords(self.image_item, event.width // 2, event.height // 2)
        self.canvas.coords(self.text_item, event.width // 2, event.height // 2)
        self.canvas.itemconfigure(self.text_item, width=max(100, event.width - 40))
        self.receiver.rescale_last()

    def _tick(self):
        try:
            img = self.receiver.frames.get_nowait()
        except queue.Empty:
            img = None
        if img is not None:
            self.photo = ImageTk.PhotoImage(img)
            self.canvas.itemconfigure(self.image_item, image=self.photo)
            self.fps_count += 1
        text = self.status_text
        self.canvas.itemconfigure(self.text_item, text=text)
        if text:
            self.canvas.tag_raise(self.text_item)
            if self.receiver.last_image is None or "stopped" in text or "Plug" in text:
                self.canvas.itemconfigure(self.image_item, image="")
                self.photo = None
                self.receiver.last_image = None

        now = time.time()
        if now - self.fps_time >= 1:
            fps = self.fps_count / (now - self.fps_time)
            self.fps_count, self.fps_time = 0, now
            top = "  [on top]" if self.on_top else ""
            self.root.title(f"PhoneMirror - {fps:.0f} fps{top}" if self.photo else f"PhoneMirror{top}")
        self.root.after(8, self._tick)

    def _toggle_fullscreen(self):
        self._set_fullscreen(not self.fullscreen)

    def _set_fullscreen(self, value):
        self.fullscreen = value
        self.root.attributes("-fullscreen", value)

    def _toggle_on_top(self):
        self.on_top = not self.on_top
        self.root.attributes("-topmost", self.on_top)

    def _save_screenshot(self):
        img = self.receiver.last_image
        if img is None:
            return
        folder = os.path.join(os.path.expanduser("~"), "Pictures")
        if not os.path.isdir(folder):
            folder = os.path.expanduser("~")
        path = os.path.join(folder, time.strftime("PhoneMirror %Y-%m-%d %H-%M-%S.png"))
        img.convert("RGB").save(path)
        self.status_text = f"Saved {path}"
        self.root.after(2000, lambda: self._set_status("") if self.status_text.startswith("Saved") else None)

    def _close(self):
        self.receiver.stop_flag = True
        self.root.destroy()

    def run(self):
        self.root.mainloop()


if __name__ == "__main__":
    if sys.platform == "win32":
        try:  # crisp rendering on high-DPI screens
            import ctypes
            ctypes.windll.shcore.SetProcessDpiAwareness(1)
        except Exception:
            pass
    Viewer().run()
