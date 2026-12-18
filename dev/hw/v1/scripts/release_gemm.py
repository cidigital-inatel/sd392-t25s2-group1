#!/usr/bin/env python3
"""Validate the combined V1 camera + GEMM16 handoff before staging a release."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
from xml.etree import ElementTree
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
XSA = 'zcu102_npu_v1_camera_gemm.xsa'
REPORTS = ('timing', 'check_timing', 'utilization', 'io', 'drc', 'cdc',
           'clock_interaction', 'route_status')
ADDRESSES = {name: 0xA0000000 + 65536*i for i, name in enumerate(
    ('axi_dma_0', 'npu_reset_gpio', 'npu_system_0', 'camera_dma', 'camera_gpio'))}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def require(ok, name):
    if not ok:
        raise ValueError('Handoff check failed: ' + name)


def validate(directory):
    xsa = directory / XSA
    with ZipFile(xsa) as z:
        require(z.testzip() is None, 'CRC')
        info = ElementTree.fromstring(z.read('xsa.xml'))
        board = info.find('./DSA/Board')
        require(board.get('Part') == 'xczu9eg-ffvb1156-2-e' and
                info.find('./DSA').get('BoardId') == 'zcu102' and
                info.find('./GenAppInfo').get('Version') == '2024.2', 'target')
        bit = XSA[:-4] + '.bit'
        require([n for n in z.namelist() if n.endswith('.bit')] == [bit] and
                z.getinfo(bit).file_size > 0, 'bitstream')
        bit_sha = sha(z.read(bit))
        hwh = ElementTree.fromstring(z.read('npu_system.hwh'))
    instances = {m.get('INSTANCE'): {p.get('NAME'): p.get('VALUE')
                 for p in m.findall('./PARAMETERS/PARAMETER')} for m in hwh.findall('.//MODULE')}
    require('ov7670_camera' in instances and 'camera_fifo' in instances and
            instances['npu_system_0']['ENABLE_GEMM'] == '1', 'accelerator')
    for dma, width, tx in [('axi_dma_0', '20', '1'), ('camera_dma', '23', '0')]:
        params = instances[dma]
        require(params['C_INCLUDE_SG'] == '0' and params['C_SG_LENGTH_WIDTH'] == width and
                params['C_INCLUDE_MM2S'] == tx and params['C_S_AXIS_S2MM_TDATA_WIDTH'] == '32', dma)
    require(instances['axi_dma_0']['C_M_AXIS_MM2S_TDATA_WIDTH'] == '64', 'MM2S width')
    addresses = {n.get('INSTANCE'): int(n.get('BASEVALUE'), 16)
                 for n in hwh.findall('.//MEMRANGE') if n.get('INSTANCE') in ADDRESSES}
    require(addresses == ADDRESSES, 'memory map')
    reports = {name: (directory / 'reports' / (name + '_routed.rpt')).read_text() for name in REPORTS}
    lines = reports['timing'].splitlines()
    i = next(i for i, line in enumerate(lines) if line.strip().startswith('WNS(ns)'))
    timing = dict(zip(('wns', 'whs', 'wpws'), [float(lines[i+2].split()[j]) for j in (0, 4, 8)]))
    require(all(v >= 0 for v in timing.values()), 'timing')
    require('unconstrained_internal_endpoints (0)' in reports['check_timing'], 'internal paths')
    require(not re.search(r'\|\s*Error\s*\|', reports['drc']), 'DRC')
    require(re.search(r'nets with routing errors\.+\s*:\s*0\s*:', reports['route_status']), 'route')
    pins = {f'cam_d[{i}]': pin for i, pin in enumerate('A20 B20 A22 A21 B21 C21 C22 D21'.split())}
    pins.update(cam_pclk='D20', cam_href='E20', cam_vsync='D22', cam_xclk='E22',
                cam_sioc='F20', cam_siod='G20', cam_reset='J20', cam_pwdn='J19')
    rows = [[x.strip() for x in line.split('|')] for line in reports['io'].splitlines()]
    actual = {r[2]:r[1] for r in rows if len(r)>7 and r[2].startswith('cam_')
              and r[6:8] == ['LVCMOS33','47']}
    require(pins == actual, 'J55/J87')
    manifest = dict(board='ZCU102', vivado='2024.2', version='0x00010001', xsa=XSA,
                    xsa_sha256=sha(xsa.read_bytes()), bit_sha256=bit_sha, timing_ns=timing,
                    addresses={name:hex(addr) for name,addr in ADDRESSES.items()},
                    petalinux_build='pending', physical_board_test='pending')
    return manifest, reports


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--from-build', action='store_true')
    args = parser.parse_args()
    release = ROOT / 'releases/camera_gemm'
    build = ROOT / 'build/integration_camera_gemm'
    if args.from_build:
        manifest, reports = validate(build)
        (release / 'reports').mkdir(parents=True, exist_ok=True)
        shutil.copy2(build / XSA, release / XSA)
        for name, text in reports.items():
            lines = [line.split(' -file ', 1)[0].rstrip() if re.match(r'^\|\s*Command\s*:',line)
                     else line.rstrip() for line in text.splitlines() if not re.match(r'^\|\s*Host\s*:',line)]
            (release / 'reports' / (name+'_routed.rpt')).write_text('\n'.join(lines).rstrip()+'\n')
        (release / 'manifest.json').write_text(json.dumps(manifest,indent=2)+'\n')
    manifest, reports = validate(release)
    require(json.loads((release / 'manifest.json').read_text()) == manifest, 'manifest')
    files = [XSA, 'manifest.json'] + ['reports/'+name+'_routed.rpt' for name in reports]
    sums = ''.join(f'{sha((release/file).read_bytes())}  {file}\n' for file in sorted(files))
    if args.from_build:
        (release / 'SHA256SUMS').write_text(sums)
    require((release / 'SHA256SUMS').read_text() == sums, 'hashes')
    print(json.dumps(manifest, indent=2))


if __name__ == '__main__':
    main()
