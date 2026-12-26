#!/usr/bin/env python3
"""
Test du partage des voies (pilote son de la ROM modifié par rom_patches.py) :
la musique et les bruitages ne doivent plus se couper.

Seul le pilote (banque 12) est exécuté, par py65, au rythme du jeu (4 appels
par image). Des bruitages sont lancés pendant chaque musique :
  - la musique doit écrire les mêmes valeurs aux mêmes instants que sans eux ;
  - les bruitages, les mêmes que sans la musique ;
  - une musique qui démarre n'arrête pas un bruitage, sauf $61 et plus.

Usage : python sound_test.py     (code de sortie 1 en cas d'écart)
"""

import sys

from nes_probe import boot, run_frames

PLAY, TICK = 0x8001, 0x8163
SFX_REGS = set(range(0x4018, 0x401C)) | {0x400C, 0x400E, 0x400F}
SFX = [0x07, 0x09, 0x0D, 0x15, 0x1F, 0x47, 0x4D, 0x09, 0x53, 0x07]       # tirs, impacts, explosions


def call(nes, cpu, pc, a=0):
    cpu.a, cpu.pc, cpu.sp = a, pc, 0xF0
    nes.ram[0x1F1], nes.ram[0x1F2] = 0xFF, 0x00       # le RTS final mène en $0100
    while cpu.pc != 0x100:
        cpu.step()


def play(nes, cpu, music, sfx, ticks):
    """-> (écritures de la musique, des bruitages) : (instant, registre, valeur)"""
    nes.ram[0x680:0x7B0] = bytes(0x130)
    nes.ram[0x76], nes.ram[0x78], nes.ram[0x46] = 1, 0, 0        # en jeu, sans pause
    log = []
    if music:
        call(nes, cpu, PLAY, music)
    for t in range(ticks):
        nes.apu_log = []
        if sfx and t % 90 == 40:
            call(nes, cpu, PLAY, SFX[t // 90 % len(SFX)])
        call(nes, cpu, TICK)
        log += [(t, a, v & 0xF8 if a == 0x400F else v) for a, v in nes.apu_log if a != 0x401D]   # sans effet : bits 0-2 de $400F, $401D
    return [w for w in log if w[1] not in SFX_REGS], [w for w in log if w[1] in SFX_REGS]


def main():
    nes, cpu = boot()
    run_frames(nes, cpu, 60)
    nes.prg_reg, nes.prg_swap = [12, 13], 0
    cpu.p |= cpu.INTERRUPT
    ticks = 240 * 4
    bad = 0
    fx = play(nes, cpu, 0, True, ticks)[1]
    assert len(fx) > 200 and any(a == 0x4018 for _, a, _ in fx)
    for music in range(0x73, 0xAC, 4):
        alone = play(nes, cpu, music, False, ticks)[0]
        mus, sfx = play(nes, cpu, music, True, ticks)
        ok = mus == alone and sfx == fx and len(alone) > 100
        bad += not ok
        print(f'musique ${music:02X} : {len(alone)} écritures, {"identiques" if ok else "ÉCART"}')
    for snd, kept in ((0x53, True), (0x69, False)):
        nes.ram[0x680:0x7B0] = bytes(0x130)
        call(nes, cpu, PLAY, snd)
        call(nes, cpu, PLAY, 0x7B)
        ok = (nes.ram[0x68B] == snd) == kept and nes.ram[0x686] == 0x7B
        bad += not ok
        print(f'musique pendant le son ${snd:02X} : {"correct" if ok else "ÉCART"}')
    print(f'{bad} écart(s)')
    sys.exit(bad > 0)


if __name__ == '__main__':
    main()
