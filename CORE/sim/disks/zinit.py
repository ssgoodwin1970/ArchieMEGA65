#!/usr/bin/env python3
# Simulation only: give every plain "reg" without an initial value an initial value of 0,
# as the FPGA does (Vivado initialises flip-flops to 0). Arrays are left alone.
import re, sys
src = open(sys.argv[1]).read()
def fix(m):
    decl = m.group(0)
    if '[' in decl.split('reg',1)[1].split(';')[0].replace(m.group('w') or '', '') or '=' in decl:
        return decl
    names = [n.strip() for n in m.group('names').split(',')]
    return '%sreg %s%s;' % (m.group('pre'), (m.group('w') or ''), ', '.join(n + ' = 0' for n in names))
pat = re.compile(r'(?P<pre>^[ \t]*(?:output\s+)?)reg\s+(?:signed\s+)?(?P<w>\[[^\]]+\]\s*)?(?P<names>[A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)\s*;', re.M)
sys.stdout.write(pat.sub(fix, src))
