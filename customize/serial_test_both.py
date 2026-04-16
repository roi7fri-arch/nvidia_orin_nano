#!/usr/bin/env python3
"""Try reading from both serial ports."""
import serial
import time
import sys

for port in ['/dev/ttyUSB0', '/dev/ttyACM0']:
    print(f"\n=== Testing {port} ===")
    try:
        ser = serial.Serial(port, 115200, timeout=1)
        ser.reset_input_buffer()
        
        # Send enters
        for _ in range(3):
            ser.write(b'\r\n')
            time.sleep(0.2)
        
        # Read for 3 seconds
        deadline = time.time() + 3
        data = b''
        while time.time() < deadline:
            chunk = ser.read(ser.in_waiting or 1)
            if chunk:
                data += chunk
            time.sleep(0.05)
        
        ser.close()
        print(f"Got {len(data)} bytes")
        if data:
            text = data.decode('ascii', errors='replace')
            clean = ''.join(c if c.isprintable() or c in '\n' else '' for c in text)
            for line in clean.split('\n')[:20]:
                s = line.strip()
                if s:
                    print(f"  > {s}")
    except Exception as e:
        print(f"  Error: {e}")
