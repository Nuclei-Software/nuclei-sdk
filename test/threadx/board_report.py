#!/usr/bin/env python3
"""Render the board regression report (report.md) from report.tsv + logs/.

Usage: board_report.py <report.tsv> <out dir> <matrix> <boards> <sdk root> <runboard> <gcc>
"""
import datetime
import glob
import os
import re
import subprocess
import sys


def rd(path):
    try:
        with open(path, encoding='utf-8', errors='replace') as f:
            return f.read()
    except OSError:
        return ''


def trim_log(text):
    """Drop anything printed before the banner of THIS run (stale output of the
    previous program can leak into the first bytes of a fresh serial log)."""
    text = text.replace('\r', '')
    idx = text.rfind('Nuclei SDK Build Time')
    return text[idx:] if idx > 0 else text


def serial_log(out, case):
    return trim_log(rd(os.path.join(out, 'logs', case + '.serial.log')))


def note_of(out, case):
    log = serial_log(out, case)
    m = re.search(r'Tests Passed:\s+(\d+)\s+Tests Failed:\s+(\d+)', log)
    if m:
        return 'tests %s passed, %s failed' % (m.group(1), m.group(2))
    m = re.search(r'context_fp_rvv result: (\w+)', log)
    if m:
        return 'result ' + m.group(1)
    m = re.search(r'accounted ([0-9.]+%)', log)
    if m:
        return 'accounted ' + m.group(1)
    return 'ok'


def excerpt(text, head=4, tail=12):
    lines = [l for l in text.splitlines() if l.strip()]
    if len(lines) > head + tail + 2:
        lines = lines[:head] + ['...'] + lines[-tail:]
    return '\n'.join(lines)


def main():
    tsv, out, matrix, boards, root, rb, gcc = sys.argv[1:8]
    rows = []
    for line in rd(tsv).splitlines():
        f = line.split('\t')
        if len(f) < 15:
            f += ['-'] * (15 - len(f))
        rows.append(dict(case=f[0], row=f[1], app=f[2], board=f[3], bit=f[4], ver=f[5],
                         core=f[6], ext=f[7], smp=f[8], dl=f[9], flash=f[10],
                         build=f[11], upload=f[12], run=f[13], result=f[14]))
    passed = sum(1 for r in rows if r['result'] == 'PASS')
    failed = len(rows) - passed
    vers = sorted({r['ver'] for r in rows})
    sig_ver = [v for v in vers if re.match(r'^\d', v)]
    oth_ver = [v for v in vers if not re.match(r'^\d', v)]
    out_abs = out if os.path.isabs(out) else os.path.join(root, out)

    print('# ThreadX board matrix (%s)' % datetime.datetime.now().strftime('%Y%m%d_%H%M%S'))
    print()
    print('- Result: **%s** (passed %d, failed %d)' % ('PASS' if failed == 0 else 'FAIL', passed, failed))
    print('- SDK root: %s' % root)
    print('- Matrix: %s' % matrix)
    baseline = 'signoff v' + ', v'.join(sig_ver) if sig_ver else 'none'
    if oth_ver:
        baseline += ' + ' + ', '.join(oth_ver) + ' (non signoff)'
    print('- Bit baseline: %s' % baseline)
    print('- Boards: %s' % boards)
    print('- Logs: %s/logs' % out_abs)
    print()
    print('## Tools')
    print()
    print('| tool | path | real path | version |')
    print('|---|---|---|---|')
    if gcc and os.path.exists(gcc):
        try:
            v = subprocess.run([gcc, '--version'], capture_output=True, text=True).stdout.splitlines()
        except OSError:
            v = []
        print('| gcc | %s | %s | %s |' % (gcc, os.path.realpath(gcc), v[0] if v else ''))
    if rb:
        print('| runboard | %s | %s | |' % (rb, os.path.realpath(rb)))
    ocd = ''
    for p in sorted(glob.glob(os.path.join(out, 'logs', 'ocd_*.log'))):
        m = re.search(r'Open On-Chip Debugger[^\n]*', rd(p))
        if m:
            ocd = m.group(0)
            break
    if ocd:
        print('| openocd | (captured in the per bit log) | | %s |' % ocd)
    print()
    print('| # | app | row | core | ext | smp | dl | config | flash | build | upload | run | result | note | log |')
    print('|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|')
    for i, r in enumerate(rows, 1):
        cfg = 'CORE=%s' % r['core']
        if r['ext'] not in ('', '-'):
            cfg += ' ARCH_EXT=%s' % r['ext']
        cfg += ' SMP=%s DL=%s' % (r['smp'], r['dl'])
        print('| %d | %s | %s | %s | %s | %s | %s | %s | %ss | %ss | %ss | %ss | %s | %s | [log](logs/%s.serial.log) |'
              % (i, r['app'], r['row'], r['core'], r['ext'], r['smp'], r['dl'], cfg,
                 r['flash'], r['build'], r['upload'], r['run'], r['result'],
                 note_of(out, r['case']), r['case']))
    print()
    print('## Case details')
    print()
    for r in rows:
        conf = {}
        for line in rd(os.path.join(out, 'logs', r['case'] + '.config.txt')).splitlines():
            if '=' in line:
                k, v = line.split('=', 1)
                conf[k.strip()] = v.strip()
        d = conf.get('dir', '?')
        make = conf.get('make', '').strip()
        gdb = conf.get('gdb', '')
        print('### %s (%s)' % (r['case'], r['app']))
        print()
        print('- board: `%s`' % r['board'])
        print('- bit: `%s` (signoff %s)' % (r['bit'], r['ver']))
        if make:
            print('- config: `%s`' % make)
        mk = (make + ' ') if make else ''
        print('- build: `make -C %s %sclean && make -C %s %s-j8 all`' % (d, mk, d, mk))
        print('- upload: `make -C %s %supload GDBREMOTE=%s`' % (d, mk, gdb or r['board']))
        print('- result: **%s** (flash %ss, build %ss, upload %ss, run %ss)' % (r['result'], r['flash'], r['build'], r['upload'], r['run']))
        links = ['[serial](logs/%s.serial.log)' % r['case'],
                 '[build](logs/%s.build.log)' % r['case'],
                 '[upload](logs/%s.upload.log)' % r['case']]
        ocd_name = 'ocd_%s.log' % (r['bit'][:-4] if r['bit'].endswith('.bit') else r['bit'])
        if os.path.exists(os.path.join(out, 'logs', ocd_name)):
            links.append('[openocd](logs/%s)' % ocd_name)
        print('- logs: ' + ' - '.join(links))
        print()
        ex = excerpt(serial_log(out, r['case']))
        if ex:
            print('~~~text')
            print(ex)
            print('~~~')
            print()
    print('RESULT: %s' % ('PASS' if failed == 0 else 'FAIL'))


if __name__ == '__main__':
    main()
