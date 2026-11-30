#!/usr/bin/env python3
"""Stream filter: replaces any 12-digit number (an AWS account id) with asterisks
and hides the "Who:" line of a Terraform lock message (it shows your computer user name).
Reads unbuffered so interactive prompts such as 'Enter a value:' still appear at once."""
import os
import re
import sys

PAT = re.compile(rb"(?<![0-9])[0-9]{12}(?![0-9])")
WHO = re.compile(rb"(Who:[ \t]+)[^\r\n]*")
hold = b""
out = sys.stdout.buffer
try:
    while True:
        chunk = os.read(0, 4096)
        eof = chunk == b""
        data = hold + chunk
        hold = b""
        if not eof:
            m = re.search(rb"[0-9]+$", data)
            if m and len(data) - m.start() < 64:
                hold = data[m.start():]
                data = data[: m.start()]
        out.write(WHO.sub(rb"\1(hidden)", PAT.sub(b"************", data)))
        out.flush()
        if eof:
            break
except (BrokenPipeError, KeyboardInterrupt):
    pass
