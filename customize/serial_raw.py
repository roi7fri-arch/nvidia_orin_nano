#!/usr/bin/env python3
"""Raw serial reader - just show what comes from the port."""
import serial
import time

ser = serial.Serial('/dev/ttyUSB0', 115200, timeout=1)
ser.reset_input_buffer()

# Send a few enters
for _ in range(3):
    ser.write(b'\r\n')
    time.sleep(0.2)

# Read everything for 5 seconds
deadline = time.time() + 5
data = b''
while time.time() < deadline:
    chunk = ser.read(ser.in_waiting or 1)
    if chunk:
        data += chunk
    time.sleep(0.05)

ser.close()

print(f"Got {len(data)} bytes")
print("--- HEX DUMP (first 200 bytes) ---")
print(data[:200].hex(' '))
print("--- PRINTABLE ---")
text = data.decode('ascii', errors='replace')
clean = ''.join(c if c.isprintable() or c in '\n\r\t' else '?' for c in text)
for line in clean.split('\n')[:30]:
    s = line.strip()
    if s:
        print(repr(s))
