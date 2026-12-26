#!/usr/bin/env python3
"""
Test de la liste d'objets écrite par le GPU (gpu_ol, source/gpu.s).

Le programme démarre dans jag_sim.py, puis chaque essai tire au hasard les
bandes (défilement, miroir, plan, banques vides) et les rectangles de sprites,
exécute gpu_ol dans l'émulateur RISC et compare, pixel par pixel, l'image que
l'Object Processor affiche avec cette liste (jag_sim.compose_ol) à celle
calculée directement depuis les bandes.

Usage : python ol_test.py [essais] [graine]     (après python build.py)
"""

import os
import random
import struct
import sys

import jag_sim
from jrisc import JRisc, Memory

G_RAM, G_FLAGS, CLUT = 0xF03000, 0xF02100, 0xF00400
NT = 256 * 240


class Mem(Memory):
    def __init__(self, syms):
        super().__init__()
        self.syms = syms

    def rd(self, a, n):
        return self.data[a:a + n]


def main():
    trials = int(sys.argv[1]) if len(sys.argv) > 1 else 24
    rnd = random.Random(int(sys.argv[2]) if len(sys.argv) > 2 else 1)
    s = jag_sim.symbols()
    sim = jag_sim.Sim(s)
    while sim.r32(jag_sim.LEVEL0) != s['jag_int']:   # listes prêtes (InitObjectLists), aucune interruption encore
        sim.step_frame()
    m = Mem(s)
    m.data[:0x200000] = sim.rd(0, 0x200000)
    m.w16(0xF00058, 0)
    for i in range(256):
        m.w16(CLUT + 2 * i, i)                       # une couleur par index
    code = open(os.path.join(jag_sim.OUT, 'CrisisForce.bin'), 'rb').read()
    m.data[G_RAM:G_RAM + s['GPUCodeEnd'] - s['GPUCode']] = code[s['GPUCode'] - 0x4000:s['GPUCodeEnd'] - 0x4000]
    m.data[s['bg_planes']:s['bg_planes'] + 8 * NT] = bytes(rnd.choices(range(16), k=8 * NT))
    m.w32(s['ol_wbuf'], s['ObjectListM1'])           # (choisi par TakeSnapshot)
    bad = 0
    for t in range(trials):
        nb, mirror, mask = rnd.randint(1, 12), t % 4, rnd.choice((0x1E, 0x1E, 0x1E, 0x08, 0x10))
        cuts = [0] + sorted(rnd.sample(range(1, 240), nb - 1)) + [240]
        bands = []
        for i in range(nb):
            empty = rnd.random() < .15
            b = (cuts[i], cuts[i + 1], rnd.randint(0, 511), rnd.randint(0, 479), rnd.choice((0x80, 0x90)), 0, rnd.randint(0, 3))
            bands.append((*b, empty))
            a = s['snap_bands'] + 48 * i
            m.data[a:a + 44] = struct.pack('>4H2BH8L', *b, *[s['chr_rom'] + 1024 * (0x43 if empty else k) for k in range(8)])
        m.w32(s['snap_nbands'], nb)
        m.data[s['snap_regs'] + 33] = mask
        m.data[s['snap_regs'] + 36] = mirror
        for layer, (name, log) in enumerate((('front', 'gs_logf'), ('behind', 'gs_logb'))):
            buf, n = s[f'spr_{name}0'], 2 * layer
            m.data[buf:buf + NT] = bytes(NT)
            m.w32(s[f'snap_{name}'], buf)
            end = s['spr_lists'] + 256 * n
            for _ in range(rnd.choice((0, 1, 4))):
                x, y, tall = rnd.randint(0, 248), rnd.randint(0, 239), rnd.randint(0, 1)
                m.w32(end, tall << 31 | y << 16 | x)
                end += 4
                for r in range(y, min(240, y + (16 if tall else 8))):
                    m.data[buf + r * 256 + x:buf + r * 256 + x + 8] = bytes([16 + layer]) * 8
            m.w32(s[log], end)
            m.w32(s[log] + 4, s['spr_end'] + 4 * n)
        m.w32(s['gpu_busy'], 1)
        gpu = JRisc(m, G_RAM, G_FLAGS)
        gpu.pc = s['gpu_ol']
        while m.r32(s['gpu_busy']):
            gpu.step()
            if gpu.steps > 20000:
                sys.exit(f'essai {t} : GPU bloqué en ${gpu.pc:06X}')
        size = 16 * m.r32(s['ol_wcount']) + 24       # RefreshOL
        src = m.r32(s['ol_wbuf'])
        m.data[s['ObjectList']:s['ObjectList'] + size] = m.data[src:src + size]
        # image attendue ; colonnes 256-263 : cache du bord droit (CLUT 255)
        want = bytearray()
        for y in range(240):
            l0, _, x0, y0, _, _, plane, empty = next(b for b in bands if b[0] <= y < b[1])
            ly = (y0 + y - l0) % 480
            for x in range(256):
                nx, ny = (x0 + x) % 512 // 256, ly // 240
                a = s['bg_planes'] + (2 * plane + (nx, ny, 0, 1)[mirror]) * NT + ly % 240 * 256 + (x0 + x) % 256
                c = m.data[s['spr_front0'] + y * 256 + x] if mask & 16 else 0
                c = c or (m.data[a] if mask & 8 and not empty else 0)
                want.append(c or (m.data[s['spr_behind0'] + y * 256 + x] if mask & 16 else 0))
            want += b'\xff' * 8
        clut = {(0, (i & 63) * 255 // 63, (i >> 6) * 255 // 31): i for i in range(256)}
        px = jag_sim.compose_ol(m).load()
        got = bytes(clut[px[32 + x, y]] for y in range(240) for x in range(264))
        if got != want:
            bad += 1
            k = next(i for i in range(len(got)) if got[i] != want[i])
            print(f'essai {t} (miroir {mirror}, $2001 = ${mask:02X}) : écart en x = {k % 264}, y = {k // 264}')
    print(f'{trials} listes, {bad} écart(s)')
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
