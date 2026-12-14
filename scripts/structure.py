"""Offline sanity check only. Compare named instance connections to ANSI ports."""
from pathlib import Path
import re

files = {p.stem: re.sub(r'//.*', '', p.read_text()) for p in Path('rtl').glob('*.sv')}
assert set(files) == {'pe','accelerator_top','requantize','systolic_array',
                      'mnist_engine','fpga_uart_top'}
ports = {}
for name, src in files.items():
    assert re.search(r'\bmodule\s+'+name+r'\b', src)
    stack = []
    for token in re.findall(r'\b(?:module|endmodule|begin|end|case|endcase)\b|[][(){}]', src):
        pairs = {'endmodule':'module','end':'begin','endcase':'case',')':'(',']':'[','}':'{'}
        if token in pairs:
            assert stack.pop() == pairs[token], (name, token)
        else:
            stack.append(token)
    assert not stack
    header = src[src.index('input wire'):src.index(');')]
    ports[name] = [field.split()[-1] for field in header.split(',')]
    assert len(set(ports[name])) == len(ports[name])
for parent, child, instance in [('accelerator_top','systolic_array','grid'),
                                 ('accelerator_top','requantize','post'),
                                 ('systolic_array','pe','u_pe'),
                                 ('mnist_engine','accelerator_top','core'),
                                 ('mnist_engine','requantize','post'),
                                 ('fpga_uart_top','mnist_engine','engine')]:
    args = re.split(r'\b'+instance+r'\s*\(', files[parent])[1].split(');')[0]
    assert sorted(re.findall(r'\.(\w+)\(', args)) == sorted(ports[child])
print('PASS balanced RTL blocks and named connections (structural check only)')
