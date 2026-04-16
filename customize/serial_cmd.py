#!/usr/bin/env python3
"""Send command via serial and capture response."""
import serial
import time
import sys

PORT = '/dev/ttyUSB0'
BAUD = 115200

def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else 'hostname'
    
    ser = serial.Serial(PORT, BAUD, timeout=1)
    # Flush any pending data
    ser.reset_input_buffer()
    ser.reset_output_buffer()
    time.sleep(0.1)
    
    # Read and discard any pending output
    ser.read(ser.in_waiting or 1)
    
    # Send Enter to get a clean prompt
    ser.write(b'\r\n')
    time.sleep(0.3)
    ser.read(ser.in_waiting or 1)  # discard prompt
    
    # Send marker + command + marker
    full_cmd = f'echo "START_MARKER_12345"; {cmd}; echo "END_MARKER_12345"\r\n'
    ser.write(full_cmd.encode())
    
    # Read response with timeout
    output = b''
    deadline = time.time() + 10
    while time.time() < deadline:
        chunk = ser.read(ser.in_waiting or 1)
        if chunk:
            output += chunk
            # Check if we got end marker
            if b'END_MARKER_12345' in output:
                break
        time.sleep(0.1)
    
    ser.close()
    
    # Decode and clean
    text = output.decode('ascii', errors='replace')
    # Remove control chars except newline
    clean = ''.join(c if c.isprintable() or c == '\n' else '' for c in text)
    
    # Extract between markers
    lines = clean.split('\n')
    capturing = False
    for line in lines:
        line = line.strip()
        if 'START_MARKER_12345' in line:
            capturing = True
            continue
        if 'END_MARKER_12345' in line:
            break
        if capturing and line:
            print(line)

if __name__ == '__main__':
    main()
