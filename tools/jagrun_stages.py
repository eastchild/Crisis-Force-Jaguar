#!/usr/bin/env python3
"""
Contrôle de chaque niveau dans jagrun (jaguar-tools : temps mesurés sur la
console, https://github.com/budfolk/jaguar-tools), en NTSC et en PAL : build
--autotest --stage N, RAM et registres aléatoires au départ (--dirty-start),
relevé des pièges du matériel (--audit), compteurs du programme et capture.

  python jagrun_stages.py [niveaux, ex. 1,2,5] [images] [--snaps=dossier]

--snaps : garde les captures (dossier/stageN_ntsc.png, stageN_pal.png) : à regarder.
Dossier hors de output/, que build.py vide. Sans --snaps : pas de capture.
Code de sortie 1 si erreur du runtime, exception 68000, piège relevé, ou code du jeu passé par
l'interpréteur de secours (interp : environ 10 fois plus lent, code non recompilé).
Pour voir loin dans les niveaux, faire un essai long avant chaque version (20000 images : 10 à 15 min par niveau).
Variable : JAGRUN (jagrun.exe).
"""

import os
import re
import subprocess
import sys

from check_hw_rules import symbols

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(PROJECT_DIR, 'output')
JAGRUN = os.environ.get('JAGRUN', r'D:\source_codes\jaguar-tools\bin\jagrun.exe')
SEED = '7'
STACK = 0x1FF000        # move sr,-(sp) relit la pile avant de l'écrire (68000) : pas un piège


def traps(text):
    """Lignes de --audit, sauf deux fausses alertes : lecture de la pile jamais écrite, et
    centrage (calques de sprites rognés à gauche : ils ne font pas la largeur de l'image)"""
    found = re.findall(r'^  \[.*$', text, re.M)
    return [t for t in found if 'Picture off centre' not in t
            and not ('reads DRAM the program never wrote' in t
                     and int(re.search(r'address \$([0-9A-F]+)', t)[1], 16) >= STACK)]


def run_stage(stage, frames, snaps):
    """-> réussi"""
    r = subprocess.run([sys.executable, os.path.join(PROJECT_DIR, 'build.py'), '--autotest', '--stage', str(stage)],
                       capture_output=True, text=True, encoding='utf-8', errors='replace')
    if r.returncode:
        print(f'niveau {stage} : build échoué', flush=True)
        return False
    s = symbols()
    peeks = {'err': (s['rt_vars'] + 58, 2), 'exc': (s['exc_vec'], 2),
             'interp': (s['rt_vars'] + s['rt_interp_count'], 4), 'vbl': (s['rt_vars'] + s['rt_frame'], 4)}
    peeks['ip_log'] = (s['ip_log'], 16)         # 2 entrées du journal de l'interpréteur (gen_interp.py)
    peeks.update((n, (s['stat_' + n], 4)) for n in ('nmi', 'drawn', 'lag', 'gpubusy'))
    runs = {}
    for tv in ('ntsc', 'pal'):
        cmd = [JAGRUN, os.path.join(OUT, 'CrisisForce.j64'), '--frames', str(frames), '--dirty-start', SEED, '--audit']
        if snaps:
            cmd += ['--shot', os.path.join(snaps, f'stage{stage}_{tv}.png')]
        for a, n in peeks.values():
            cmd += ['--peek', f'{a:X},{n}']
        runs[tv] = subprocess.Popen(cmd + (['--pal'] if tv == 'pal' else []), stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, text=True, errors='replace')
    ok = True
    for tv, p in runs.items():
        text = p.communicate()[0]
        val = {}
        for name, (a, n) in peeks.items():
            m = re.search(rf'^\W*0*{a:X}\b\W*((?:[0-9A-F]{{2}} ?)+)', text, re.M | re.I)
            val[name] = int(m[1].replace(' ', '')[:2 * n], 16) if m else None
        bad = traps(text)
        log = val.pop('ip_log')
        ok &= p.returncode == 0 and val['err'] == 0 and val['exc'] == 0 and val['interp'] == 0 and not bad and bool(val['nmi'])
        print(f'niveau {stage} {tv} : ' + ' '.join(f'{k}={v}' for k, v in val.items()) + f' ; {len(bad)} piège(s)', flush=True)
        for t in bad:
            print(t[:260], flush=True)
        if val['interp']:           # adresse 6502 (.w), appelant 68000 (.l), pile (.w)
            print(f'  interpréteur : journal {log:032X}', flush=True)
    return ok


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    stages = [int(x) for x in args[0].split(',')] if args else list(range(1, 8))
    frames = int(args[1]) if len(args) > 1 else 900
    snaps = next((os.path.abspath(a[8:]) for a in sys.argv[1:] if a.startswith('--snaps=')), None)
    if snaps:
        os.makedirs(snaps, exist_ok=True)
    try:
        results = [run_stage(st, frames, snaps) for st in stages]
    finally:            # la cartouche de test ne reste pas dans output/
        subprocess.run([sys.executable, os.path.join(PROJECT_DIR, 'build.py')], check=True)
    sys.exit(not all(results))


if __name__ == '__main__':
    main()
