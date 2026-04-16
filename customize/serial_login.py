#!/usr/bin/env python3
"""Try to login via serial - the device might be at login prompt."""
import serial
import time

ser = serial.Serial('/dev/ttyUSB0', 115200, timeout=2)
ser.reset_input_buffer()

def send_and_read(text, wait=2):
    ser.write(text.encode())
    time.sleep(wait)
    data = ser.read(ser.in_waiting or 1)
    text_out = data.decode('ascii', errors='replace')
    clean = ''.join(c if c.isprintable() or c in '\n' else '' for c in text_out)
    return clean

# Try sending enter a few times
print("Sending enters...")
resp = send_and_read('\r\n\r\n\r\n', 2)
print(f"Got {len(resp)} chars: {repr(resp[:500])}")

# Try login
print("\nSending 'ubuntu' as username...")
resp = send_and_read('ubuntu\r\n', 2)
print(f"Got {len(resp)} chars: {repr(resp[:500])}")

# Try password
print("\nSending 'ubuntu' as password...")
resp = send_and_read('ubuntu\r\n', 3)
print(f"Got {len(resp)} chars: {repr(resp[:500])}")

# Try a command
print("\nSending hostname...")
resp = send_and_read('hostname\r\n', 2)
print(f"Got {len(resp)} chars: {repr(resp[:500])}")

ser.close()
