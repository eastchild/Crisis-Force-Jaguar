;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Crisis Force - Routines 6502 réécrites en 68000 natif (HLE)
;; nes_hle.s - remplacent des routines chaudes du code recompilé, avec les
;; mêmes effets en mémoire (vérifiés par tools/recomp_test.py).
;;
;; Appel : comme une routine recompilée (JSR : a2 déjà décrémenté de 2) ;
;; retour : addq.w #2,a2 / rts. Registres : d0-d2 = A/X/Y (X/Y propres sur
;; 16 bits au retour), d6/a2/a4-a6 conservés.
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; Page zéro relative à a5 (= RAM + $80)
ZP              equ -$80

    .text

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; $EAE7 (banque fixe) : boucle principale du jeu. Tout se passe dans le
;; NMI ; la boucle ne fait qu'avancer le générateur pseudo-aléatoire ($2A,
;; JSR $EAED) en attendant. Ici : un pas, puis stop #$2000 jusqu'à
;; l'interruption suivante (VBL / NMI, PIT / IRQ), au lieu de tourner en
;; lisant la RAM et la ROM : le bus reste au GPU et à l'OP (skill :
;; « do not let the 68000 busy-wait on RAM »). Ne revient jamais.
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

hle_idle:
    subq.w  #2,a2
    jsr     LFEAED
    .if ^^defined PERFHUD
    move.w  VC,d3                      ; début de l'attente (HUD perfhud)
    andi.w  #$7FF,d3
    move.w  d3,idle_vc
    st      idle_on
    .endif
hle_idle_stop:
    stop    #$2000
    bra.s   hle_idle

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; $FEC4C (banque fixe) : lecture des manettes. STY $4016 (1 puis 0), puis
;; 8 fois : bit lu de $4016 -> ROL $00,X, de $4017 -> ROL $01,X ($04 / $05 =
;; dernières valeurs lues). Sortie : A = $30, Y = 0, Z = 1, N = 0, retenue =
;; ancien bit 0 de $01,X (sorti par le dernier ROL).
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

hle_pads:
    clr.b   rt_padstrobe(a6)
    move.b  rt_pad(a6),d4              ; 8e lecture : bit 7 | $40
    rol.b   #1,d4
    andi.b  #1,d4
    ori.b   #$40,d4
    move.b  d4,ZP+$04(a5)
    move.b  rt_pad2(a6),d4
    rol.b   #1,d4
    andi.b  #1,d4
    ori.b   #$40,d4
    move.b  d4,ZP+$05(a5)
    lea     ZP(a5,d1.w),a0
    move.b  (a0),d0
    move.b  1(a0),d2
    move.b  rt_pad(a6),d4              ; bits lus du 0 (A) au 7
    move.b  rt_pad2(a6),d5
    moveq   #7,d3
.lpb:
    lsr.b   #1,d4
    roxl.b  #1,d0
    lsr.b   #1,d5
    roxl.b  #1,d2                      ; X : bit sorti (dernier = retenue finale)
    dbra    d3,.lpb
    move.b  d0,(a0)
    move.b  d2,1(a0)
    st      rt_padshift(a6)            ; registres vidés (remplis de 1)
    st      rt_padshift2(a6)
    moveq   #$30,d0                    ; (moveq ne touche pas X)
    moveq   #0,d2                      ; Y = 0 : Z = 1, N = 0
    addq.w  #2,a2
    rts

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; $8001 (banque 4) : objets (tableaux en WRAM $6000-$61FF) -> OAM ($0200)
;; Pour chaque objet visible, son métasprite (pièces dy/tuile/attr/dx)
;; est écrit dans la page OAM, avec miroirs, palette imposée, découpage
;; hors écran, ordre tournant ($6740 : +$44 par frame) ; les entrées
;; restantes sont cachées (Y = $F4).
;; L'état de l'objet reste en registres ; les variables de page zéro du jeu
;; ($00-$0F, $14) ne sont écrites qu'à la fin (.lzp), pour le dernier objet.
;; Registres : d7 = X de la boucle ($0A), d1 = index OAM ($09), d2 = entrées
;; libres ($08), a1 = page OAM. (a2, a4-a6 : contexte 6502, une IRQ peut survenir.)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

hle_sprites:
    lea     nes_ram+$200,a1
    clr.b   hle_hud+1                  ; pas de HUD noté (affichage, cf. TakeSnapshot)
    clr.b   hle_xedge_n                ; morceaux au bord haut / gauche (affichage)
    clr.b   ZP+$1A(a5)
    ;; Table des métasprites du niveau : Y = $59*2, ou $0E (écran titre...)
    move.b  ZP+$20(a5),d3
    add.b   d3,d3
    cmp.b   ZP+$21(a5),d3
    bne.s   .lc2
    cmpi.b  #2,d3
    beq.s   .lstage
.lc2:
    cmpi.b  #4,ZP+$20(a5)
    bne.s   .ly0e
    cmpi.b  #2,ZP+$45(a5)
    bne.s   .ly0e
    cmpi.b  #8,ZP+$4E(a5)
    bcs.s   .lstage
    addq.b  #1,ZP+$1A(a5)
.lstage:
    moveq   #0,d2
    move.b  ZP+$59(a5),d2
    add.b   d2,d2
    bra.s   .ltab
.ly0e:
    moveq   #$0E,d2
.ltab:
    movea.l rt_slotptr+0(a6),a0
    lea     $218(a0),a0
    move.b  (a0,d2.w),ZP+$18(a5)
    move.b  1(a0,d2.w),ZP+$19(a5)
    moveq   #$40,d2
    moveq   #0,d1
    move.b  $740(a4),d1                ; $6740 += $44
    addi.b  #$44,d1
    move.b  d1,$740(a4)
    st      rt_hlejobj(a6)
    ;; adresses des métasprites gardées tant que les banques et la table du
    ;; niveau ne changent pas
    move.l  rt_slotbank(a6),d3
    move.w  ZP+$18(a5),d4
    cmp.l   rt_hlekey(a6),d3
    bne.s   .lflush
    cmp.w   rt_hlekey+4(a6),d4
    beq.s   .lkey
.lflush:
    move.l  d3,rt_hlekey(a6)
    move.w  d4,rt_hlekey+4(a6)
    lea     hle_mcache,a0
    move.w  #511,d3
    moveq   #0,d4
.lfc:
    move.l  d4,(a0)+
    dbra    d3,.lfc
    .if ^^defined RT_JAGUAR
    st      hle_isig                   ; ordre de l'introduction à refaire
    .endif
.lkey:
    move.l  d6,-(sp)
    .if ^^defined RT_JAGUAR
    ;; Introduction ($20 = $21 = 1) : gros objets devant les petits. Le jeu change
    ;; à chaque image la première entrée OAM ($6740), donc les priorités : deux
    ;; objets qui se croisent se mélangeaient. Ici, première entrée fixe et objets
    ;; dessinés par nombre de pièces décroissant ; rt_wr_4014 (hle_order) range
    ;; l'OAM affichée dans cet ordre.
    cmpi.w  #$0101,ZP+$20(a5)
    seq     hle_order
    beq     .lintro
    .endif
    moveq   #0,d7                      ; $0A
    ;; ($08 ne change qu'en dessinant : testé après chaque objet dessiné)
.lscan:
    move.b  (a4,d7.w),d3               ; $6000,X : numéro de métasprite
    bne.s   .lfound
.lnext:
    addq.b  #1,d7
    cmpi.b  #$3A,d7
    bcc.s   .lsend
    moveq   #3,d3
    and.b   d7,d3
    bne.s   .lscan                     ; case non alignée : une par une
.lscan4:
    tst.l   (a4,d7.w)                  ; 4 cases vides d'un coup (au-delà de $39 :
    bne.s   .lscan                     ;  autres données, retour case par case)
    addq.b  #4,d7
    cmpi.b  #$3A,d7
    bcs.s   .lscan4
.lsend:
    moveq   #$3A,d7
    bra     .lafter
.lfound:
    tst.b   ZP+$1A(a5)
    beq.s   .ldraw
    cmpi.b  #$20,d7
    bcc.s   .ldraw
    cmpi.b  #2,d7
    bcs.s   .ldraw
    move.b  d7,d4                      ; clignotement : un objet sur deux
    move.b  ZP+$23(a5),d5
    eor.b   d5,d4
    btst    #0,d4
    beq     .lnext
.ldraw:
    bsr     .lmeta
    tst.b   d2
    beq     .lfull                     ; plus de place : RTS
    cmpi.b  #$3A,d7
    bcs     .lscan
    bra.s   .lafter
.lfull:
    bsr     .lzp
    move.l  (sp)+,d6
    bra     .lret_a0

    ;; Fin de la liste d'objets
.lafter:
    bsr     .lzp
    move.l  (sp)+,d6
    cmpi.b  #4,ZP+$20(a5)
    bne.s   .lfill
    ;; JSR $AE35 (HUD, code recompilé de la banque 5)
    moveq   #0,d1
    move.b  d7,d1
    moveq   #0,d2
    move.b  ZP+$09(a5),hle_hud         ; entrées du HUD : index de départ ($44 par entrée)
    move.b  ZP+$08(a5),hle_hud+1
    subq.w  #2,a2
    jsr     L5AE35
    move.b  hle_hud+1,d3               ; ... et nombre
    sub.b   ZP+$08(a5),d3
    move.b  d3,hle_hud+1
    lea     nes_ram+$200,a1
    tst.b   ZP+$08(a5)
    beq     .lret_a0
.lfill:
    ;; Entrées restantes cachées
    moveq   #0,d1
    move.b  ZP+$09(a5),d1
    moveq   #0,d3
    move.b  ZP+$08(a5),d3              ; entrées libres (1-64) : saut dans la suite
    mulu    #6,d3                      ; déroulée (6 octets par entrée)
    neg.w   d3
    lea     .lfle(pc),a0
    moveq   #-12,d4                    ; $F4
    moveq   #$44,d5
    jmp     (a0,d3.w)
    .rept   64
    move.b  d4,(a1,d1.w)
    add.b   d5,d1
    .endr
.lfle:
    clr.b   ZP+$08(a5)
    move.b  d1,d0
    bra.s   .lret
.lret_a0:
    moveq   #0,d0
.lret:
    movem.l d0/d2/d7,-(sp)
    bsr     .lextra
    movem.l (sp)+,d0/d2/d7
    moveq   #0,d1
    move.b  d7,d1
    andi.w  #$FF,d2
    tst.b   d0
    addq.w  #2,a2
    rts

    .if ^^defined RT_JAGUAR
.lintro:
    movea.l a4,a3                      ; mêmes objets qu'à l'image précédente ?
    lea     hle_isig,a0
    moveq   #13,d3
.lic:
    cmpm.l  (a3)+,(a0)+
    dbne    d3,.lic
    bne.s   .lisort
    cmpm.w  (a3)+,(a0)+
    beq.s   .lidraw
.lisort:                               ; tri par insertion : (pièces << 8) | objet
    movea.l a4,a3
    lea     hle_isig,a0
    moveq   #13,d3
.lis1:
    move.l  (a3)+,(a0)+
    dbra    d3,.lis1
    move.w  (a3)+,(a0)+
    move.l  #hle_iord,d6               ; fin de la liste
    moveq   #0,d7
.lis2:
    move.b  (a4,d7.w),d3
    beq.s   .lis5
    bsr     .lmaddr
    moveq   #0,d4
    move.b  (a3),d4
    lsl.w   #8,d4
    movea.l d6,a0
.lis3:
    cmpa.l  #hle_iord,a0
    beq.s   .lis4
    move.w  -2(a0),d5
    move.w  d5,d0
    clr.b   d0
    cmp.w   d4,d0
    bcc.s   .lis4
    move.w  d5,(a0)
    subq.l  #2,a0
    bra.s   .lis3
.lis4:
    move.b  d7,d4
    move.w  d4,(a0)
    addq.l  #2,d6
.lis5:
    addq.b  #1,d7
    cmpi.b  #$3A,d7
    bcs.s   .lis2
    movea.l d6,a0
    move.w  #-1,(a0)                   ; fin
    lea     hle_iord,a0
.lis6:                                 ; triée : ne garder que les numéros d'objet
    cmp.l   a0,d6
    beq.s   .lidraw
    clr.b   (a0)
    addq.l  #2,a0
    bra.s   .lis6
.lidraw:
    moveq   #$40,d2
    moveq   #0,d1
    lea     hle_iord,a0
.lid1:
    move.w  (a0)+,d7
    bmi     .lsend
    move.l  a0,-(sp)
    move.b  (a4,d7.w),d3
    bsr     .lmeta
    movea.l (sp)+,a0
    tst.b   d2
    bne.s   .lid1
    bra     .lfull
    .endif

;; Clignotement ($1A, boss...) : les objets 2-$1F sautés à cette image sont
;; dessinés dans hle_xoam (affichage seulement, ajouté à l'OAM par rt_wr_4014).
;; La mémoire du jeu reste celle de la routine d'origine.
;; hle_xoam_n = nombre d'entrées écrites (positions k*$44, comme $09).
.lextra:
    clr.b   hle_xoam_n
    tst.b   ZP+$1A(a5)
    beq     .lxr
    move.l  d6,-(sp)
    move.b  ZP+$07(a5),-(sp)           ; (seule variable du jeu écrite par .lmeta)
    lea     hle_xoam,a1
    moveq   #0,d1
    moveq   #64,d2
    moveq   #2,d7
.lxl:
    move.b  (a4,d7.w),d3
    beq.s   .lxn
    move.b  d7,d4
    move.b  ZP+$23(a5),d5
    eor.b   d5,d4
    btst    #0,d4
    bne.s   .lxn                       ; déjà dans l'OAM du jeu
    bsr     .lmeta
    tst.b   d2
    beq.s   .lxd
    bra.s   .lxn2
.lxn:
    addq.b  #1,d7
.lxn2:
    cmpi.b  #$20,d7
    bcs.s   .lxl
.lxd:
    moveq   #64,d1                     ; entrées écrites (la suivante, peut-être
    sub.b   d2,d1                      ; à demi écrite, est ignorée)
    move.b  d1,hle_xoam_n
    move.b  (sp)+,ZP+$07(a5)
    move.l  (sp)+,d6
.lxr:
    rts

;; Variables de page zéro laissées par la routine d'origine : index et place
;; dans l'OAM, puis état du dernier objet dessiné (retrouvé en remontant la liste)
.lzp:
    move.b  d2,ZP+$08(a5)
    move.b  d1,ZP+$09(a5)
    move.b  d7,ZP+$0A(a5)
    moveq   #0,d5
    move.b  d7,d5
.lzl:
    subq.w  #1,d5
    bmi     .lzr                       ; rien de dessiné
    tst.b   (a4,d5.w)
    bne.s   .lzt
    moveq   #3,d4
    and.b   d5,d4
    bne.s   .lzl
.lz4:
    tst.l   -4(a4,d5.w)                ; 4 cases vides d'un coup
    bne.s   .lzl
    subq.w  #4,d5
    bhi.s   .lz4
    bra     .lzr
.lzt:
    tst.b   ZP+$1A(a5)
    beq.s   .lzo
    cmpi.b  #$20,d5
    bcc.s   .lzo
    cmpi.b  #2,d5
    bcs.s   .lzo
    move.b  ZP+$23(a5),d4              ; sauté par le clignotement
    eor.b   d5,d4
    btst    #0,d4
    beq.s   .lzl
.lzo:
    move.b  d6,ZP+$00(a5)              ; pièces restantes
    lea     (a4,d5.w),a0
    cmp.w   rt_hlejobj(a6),d5          ; adresse de ses dernières données :
    beq.s   .lz0
    move.b  (a0),d3
    bsr     .lmaddr
    move.w  rt_hleadr(a6),rt_hleptr(a6)
.lz0:
    move.b  rt_hleptr(a6),ZP+$0F(a5)
    move.b  rt_hleptr+1(a6),ZP+$0E(a5)
    move.b  $196(a0),d3
    move.b  d3,ZP+$05(a5)
    andi.b  #$7F,d3
    move.b  d3,ZP+$14(a5)
    move.b  $AE(a0),d3
    lsl.w   #8,d3
    move.b  $74(a0),d3                 ; Y
    move.b  $15C(a0),d4
    lsl.w   #8,d4
    move.b  $122(a0),d4                ; X
    move.b  $1D0(a0),d5
    move.b  d5,ZP+$06(a5)
    bpl.s   .lz1
    subi.w  #$10,d3
.lz1:
    btst    #6,d5
    beq.s   .lz2
    subq.w  #8,d4
.lz2:
    move.b  d3,ZP+$01(a5)
    lsr.w   #8,d3
    move.b  d3,ZP+$02(a5)
    move.b  d4,ZP+$03(a5)
    lsr.w   #8,d4
    move.b  d4,ZP+$04(a5)
.lzr:
    rts

.lmiss:
    movem.l d0-d1/a0/a3,-(sp)
    bsr.s   .lmaddr                    ; a3 = données
    move.l  a3,d1
    lea     1(a3),a0
    move.b  (a3),d3                    ; nombre de pièces
    moveq   #-127,d0
.lmd:
    move.b  (a0),d5                    ; dy
    cmpi.b  #$80,d5
    beq.s   .lmdj
    cmp.b   d0,d5
    ble.s   .lmd1
    move.b  d5,d0
.lmd1:
    addq.l  #4,a0
    subq.b  #1,d3
    bne.s   .lmd
    bra.s   .lmd2
.lmdj:
    moveq   #127,d0                    ; suite ailleurs : pas de limite, noté dans le
    bset    #31,d1                     ; bit 31
.lmd2:
    ext.w   d0
    movea.l 12(sp),a3
    move.l  d1,(a3)
    move.w  d0,4(a3)
    move.l  d1,d5
    movem.l (sp)+,d0-d1/a0/a3
    bra     .lmhit

;; Métasprite d3.b -> a3 = ses données, rt_hleadr = leur adresse 6502 : table
;; $8226 (numéros < $A0) ou table du niveau ($18). Détruit d3, d5.
.lmaddr:
    moveq   #0,d5
    move.b  d3,d5
    subi.b  #$A0,d3
    bcc.s   .lm3
    add.w   d5,d5
    movea.l rt_slotptr+0(a6),a3
    lea     $226(a3),a3
    adda.w  d5,a3
    bra.s   .lmp
.lm3:
    add.b   d3,d3                      ; index 8 bits (comme Y)
    move.b  ZP+$19(a5),d5
    lsl.w   #8,d5
    move.b  ZP+$18(a5),d5
    move.w  d3,-(sp)
    bsr     .lhost
    move.w  (sp)+,d3
    andi.w  #$FF,d3
    adda.w  d3,a3
.lmp:
    move.b  1(a3),d5                   ; octet haut, octet bas
    lsl.w   #8,d5
    move.b  (a3),d5
    bra     .lhost

;; Métasprite d3 de l'objet d7 -> OAM (page a1, index d1, d2 entrées libres).
;; d7 : objet suivant au retour. Pendant le dessin : d0 = Y, d7 = objet << 16 | X,
;; a0 = entrée OAM, a3 = données, d6.b = pièces restantes, attributs =
;; (octet et d3) ouex d4 ; miroirs : bit 31 de d6 (vertical) et de d2 (horizontal)
.lmeta:
    lea     (a4,d7.w),a0
    moveq   #0,d5
    move.b  d3,d5
    lsl.w   #3,d5
    lea     hle_mcache,a3
    adda.w  d5,a3
    move.l  (a3),d5                    ; données (bit 31 : avec une suite ailleurs)
    beq     .lmiss
.lmhit:
    bmi     .lmj
.lmj1:
    moveq   #0,d0
    move.b  $74(a0),d0                 ; Y
    move.b  $AE(a0),d3
    bne     .lmyh
.lmy:
    movea.l d5,a3
    swap    d7
    clr.w   d7
    move.b  $122(a0),d7                ; X
    move.b  $15C(a0),d3
    bne     .lmxh
.lmx:
    moveq   #0,d6
    move.b  (a3)+,d6                   ; nombre de pièces
    moveq   #-1,d3
    moveq   #0,d4
    move.b  $196(a0),d5                ; palette imposée (bit 7) :
    bpl.s   .lmq                       ; (octet et $C0) ou palette
    andi.b  #$7F,d5
    move.b  d5,d4
    not.b   d5
    andi.b  #$C0,d5
    move.b  d5,d3
.lmq:
    move.b  $1D0(a0),d5                ; miroirs
    lea     (a1,d1.w),a0
    bne     .lflip
    tst.l   d1
    bmi     .lfpiece                   ; suite ailleurs : boucle générale
    ;; --- Sans miroir ---
.lpiece:
    move.b  (a3)+,d5                   ; dy
    ext.w   d5                         ; Y 16 bits + dy signé
    add.w   d0,d5
    cmpi.w  #$FF,d5
    bhi.s   .lpskip
    move.b  d5,(a0)+
    move.b  (a3)+,(a0)+                ; tuile
    move.b  (a3)+,d5                   ; attributs
    and.b   d3,d5
    eor.b   d4,d5
    move.b  d5,(a0)+
    move.b  (a3)+,d5                   ; dx
    ext.w   d5
    add.w   d7,d5
    move.b  d5,(a0)
    cmpi.w  #$FF,d5
    bhi.s   .lpxo                      ; hors écran : l'entrée sera réécrite
    addi.b  #$44,d1
    subq.b  #1,d2
    beq.s   .lpend
    lea     (a1,d1.w),a0
.lpnext:
    subq.b  #1,d6
    bne.s   .lpiece
.lpend:
    swap    d7
.lpend2:
    addq.b  #1,d7
    rts
.lpskip:
    cmpi.w  #$FFF0,d5
    bcs.s   .lpsk2
    bsr     .lyedge
.lpsk2:
    addq.l  #3,a3
    bra.s   .lpnext
.lpxo:
    subq.l  #3,a0
    bsr     .lxedge
    bra.s   .lpnext
.lmj:
    bclr    #31,d5
    bset    #31,d1                     ; boucle générale (effacé par .lfend)
    bra     .lmj1
.lmyh:
    lsl.w   #8,d3
    or.w    d3,d0
    bpl     .lmy
    move.w  4(a3),d3                   ; dy maximal de ses pièces : tout l'objet
    add.w   d0,d3                      ; au-dessus de l'écran (et du bord) ?
    cmpi.w  #-16,d3
    bge     .lmy
    tst.b   $1D0(a0)
    bne     .lmy
    moveq   #0,d6                      ; rien à dessiner, pièces toutes vues (.lzp)
    bra.s   .lpend2
.lmxh:
    lsl.w   #8,d3
    or.w    d3,d7
    bra     .lmx

    ;; --- Avec miroir(s) (ou suite ailleurs) : d5 = $06, bit 7 = vertical, bit 6 = horizontal ---
.lflip:
    eor.b   d5,d4                      ; miroirs (et priorité) inversés
    add.b   d5,d5
    bcc.s   .lf1
    bset    #31,d6
    subi.w  #$10,d0                    ; Y -= 16
.lf1:
    move.b  d5,ZP+$07(a5)
    bpl.s   .lfpiece
    bset    #31,d2
    subq.w  #8,d7                      ; X -= 8
.lfpiece:
    move.b  (a3)+,d5
    cmpi.b  #$80,d5
    beq     .lfjump
.lfp1:
    ext.w   d5
    tst.l   d6
    bpl.s   .lfy
    neg.w   d5                         ; miroir vertical : Y - dy
.lfy:
    add.w   d0,d5
    cmpi.w  #$FF,d5
    bhi.s   .lfskip
    move.b  d5,(a0)+
    move.b  (a3)+,(a0)+
    move.b  (a3)+,d5
    and.b   d3,d5
    eor.b   d4,d5
    move.b  d5,(a0)+
    move.b  (a3)+,d5
    ext.w   d5
    tst.l   d2
    bpl.s   .lfx
    neg.w   d5                         ; miroir horizontal : X - dx
.lfx:
    add.w   d7,d5
    move.b  d5,(a0)
    cmpi.w  #$FF,d5
    bhi.s   .lfxo
    addi.b  #$44,d1
    subq.b  #1,d2
    beq.s   .lfend
    lea     (a1,d1.w),a0
.lfnext:
    subq.b  #1,d6
    bne.s   .lfpiece
.lfend:
    andi.w  #$FF,d2
    ext.l   d2                         ; bits 31 effacés
    andi.l  #$FF,d1
    bra     .lpend
.lfskip:
    bsr.s   .lyedge
    addq.l  #3,a3
    bra.s   .lfnext
.lfxo:
    subq.l  #3,a0
    bsr.s   .lxedge
    bra.s   .lfnext
.lfjump:
    bsr     .ljump
    bra.s   .lfp1

;; Pièce hors écran en Y (d5 = Y 16 bits, a3 -> tuile, attributs, dx) : notée si
;; elle est juste au-dessus du bord haut (affichage seulement)
.lyedge:
    cmpi.w  #$FFF0,d5
    bcs.s   .lyr
    movem.l d3-d5,-(sp)
    move.b  (a3),hle_etmp              ; tuile
    move.b  1(a3),d5                   ; attributs
    and.b   d3,d5
    eor.b   d4,d5
    move.b  d5,hle_etmp+1
    move.w  10(sp),d3                  ; Y (d5 empilé)
    move.b  2(a3),d5                   ; dx
    ext.w   d5
    tst.l   d2
    bpl.s   .lye1
    neg.w   d5
.lye1:
    add.w   d7,d5                      ; X 16 bits
    bsr.s   .ledge
    movem.l (sp)+,d3-d5
.lyr:
    rts
;; Pièce hors écran en X (d5 = X 16 bits, a0 = son entrée OAM) : notée si elle
;; est juste à gauche du bord
.lxedge:
    cmpi.w  #$FFF8,d5
    bcs.s   .lyr
    movem.l d3-d5,-(sp)
    moveq   #0,d3
    move.b  (a0),d3
    move.b  1(a0),hle_etmp
    move.b  2(a0),hle_etmp+1
    bsr.s   .ledge
    movem.l (sp)+,d3-d5
    rts

;; Morceau partiellement hors écran en haut (Y < 0) ou à gauche (X < 0) : la
;; NES ne peut pas l'afficher (il apparaît / disparaît d'un coup au bord) ;
;; noté dans hle_xedge pour l'affichage Jaguar (rt_wr_4014, GPU) avec les
;; bits d'attributs 4 (Y négatif) et 3 (X négatif), inutilisés par la NES.
;; d3.w = Y 16 bits, d5.w = X 16 bits, hle_etmp = tuile, attributs
.ledge:
    movem.l d0-d1/a0,-(sp)
    moveq   #0,d0
    cmpi.w  #$EF,d3
    bcs.s   .le_y
    cmpi.w  #$FFF0,d3
    bcs.s   .le_r                      ; sous l'écran ou trop haut
    bset    #4,d0
.le_y:
    cmpi.w  #$100,d5
    bcs.s   .le_x
    cmpi.w  #$FFF8,d5
    bcs.s   .le_r
    bset    #3,d0
.le_x:
    tst.b   d0
    beq.s   .le_r
    moveq   #0,d1
    move.b  hle_xedge_n,d1
    cmpi.b  #32,d1
    bcc.s   .le_r
    addq.b  #1,hle_xedge_n
    lsl.w   #2,d1
    lea     hle_xedge,a0
    adda.w  d1,a0
    move.b  d3,(a0)+
    move.b  hle_etmp,(a0)+
    move.b  hle_etmp+1,d1
    andi.b  #$E7,d1
    or.b    d0,d1
    move.b  d1,(a0)+
    move.b  d5,(a0)
.le_r:
    movem.l (sp)+,d0-d1/a0
    rts

;; JSR $8209 : suite des pièces à une autre adresse (octets suivants) -> a3, d5 =
;; premier octet (dy)
.ljump:
    move.w  d3,-(sp)
    move.b  1(a3),d5                   ; haut
    lsl.w   #8,d5
    move.b  (a3),d5                    ; bas
    bsr.s   .lhost
    move.w  rt_hleadr(a6),rt_hleptr(a6)
    swap    d7
    move.w  d7,rt_hlejobj(a6)
    swap    d7
    move.w  (sp)+,d3
    move.b  (a3)+,d5
    rts

;; d5.w = adresse 6502 ($8000-$FFFF) -> a3 = adresse hôte (banque courante),
;; rt_hleadr = l'adresse 6502. Détruit d3, d5.
.lhost:
    move.w  d5,rt_hleadr(a6)
    moveq   #$60,d3
    and.b   rt_hleadr(a6),d3           ; fenêtre (bits 13-14) * 4
    lsr.b   #3,d3
    movea.l rt_slotptr(a6,d3.w),a3
    andi.w  #$1FFF,d5
    adda.w  d5,a3
    rts

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Déplacement des objets (banque 5) : position (fraction, bas, haut) +=
;; vitesse signée (fraction, entier). a0 = WRAM + numéro d'objet.
;; X de la 68000 = retenue, gardée du premier add au dernier addx.
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

    .macro  MOVEAXIS vfrac,frac,vint,low,high
    move.b  \vfrac(a0),d0
    add.b   d0,\frac(a0)
    move.b  \vint(a0),d0
    smi     d2
    move.b  \low(a0),d3
    addx.b  d0,d3
    move.b  d3,\low(a0)
    move.b  \high(a0),d3
    addx.b  d2,d3
    svs     d6
    move.b  d3,\high(a0)
    .endm

    ;; pareil sans l'état de sortie (d3, d6) ; d4 = 0
    .macro  MOVEFAST vfrac,frac,vint,low,high
    move.b  \vfrac(a0),d0
    add.b   d0,\frac(a0)
    move.b  \vint(a0),d0
    smi     d2
    move.b  \low(a0),d3
    addx.b  d0,d3
    move.b  d3,\low(a0)
    addx.b  d4,d2                      ; octet haut : +1, -1 ou inchangé
    tst.b   d2
    beq.s   .mf\~
    add.b   d2,\high(a0)
.mf\~:
    .endm

;; $B21C : objets 0-$1F, en Y puis en X.
;; Sortie : X = $20, A / Y / V du dernier calcul, retenue = 1, Z = 1, N = 0.
hle_move:
    movea.l a4,a0
    moveq   #$20-2,d1
    moveq   #0,d4
.lm_:
    MOVEFAST 754,58,696,116,174
    MOVEFAST 870,232,812,290,348
    addq.l  #1,a0
    dbra    d1,.lm_
    MOVEAXIS 754,58,696,116,174
    MOVEAXIS 870,232,812,290,348
    move.b  d3,d0
    andi.w  #$FF,d2
    moveq   #$20,d1
hle_ret_c1:
    moveq   #0,d3                      ; Z = 1, N = 0, retenue = 1
    ori.b   #$10,ccr
    addq.w  #2,a2
    rts

;; $B1D3 : objets 0-$1F, Y += 1. Sortie : X = $20, retenue = 1, Z = 1, N = 0.
hle_ydown:
    lea     116(a4),a0
    moveq   #$20-1,d1
.ly_:
    addq.b  #1,(a0)+
    beq.s   .lyc
.lyn:
    dbra    d1,.ly_
    moveq   #$20,d1
    bra.s   hle_ret_c1
.lyc:
    addq.b  #1,174-116-1(a0)
    bra.s   .lyn

;; $B8DA : objets $20-$2B actifs (type non nul), en X, puis Y += $AC ; sortis à
;; droite (X = $1xx, xx >= $18) : reviennent à gauche (X = $FFE0).
;; Sortie : X = $2C, A = dernière valeur lue, retenue = 1, Z = 1, N = 0.
hle_move2:
    lea     $20(a4),a0
    moveq   #$2C-$20-1,d1
.l2_:
    move.b  (a0),d0
    beq.s   .l2n
    MOVEAXIS 870,232,812,290,348
    move.b  ZP+$AC(a5),d0
    add.b   d0,116(a0)
    svs     d6
    bcc.s   .l2x
    addq.b  #1,174(a0)
.l2x:
    move.b  d3,d0                      ; X haut
    cmpi.b  #1,d0
    bne.s   .l2n
    move.b  290(a0),d0
    cmpi.b  #$18,d0
    bcs.s   .l2n
    st      348(a0)
    moveq   #-32,d0
    move.b  d0,290(a0)
.l2n:
    addq.l  #1,a0
    dbra    d1,.l2_
    andi.w  #$FF,d2
    moveq   #$2C,d1
    bra     hle_ret_c1

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Banques CHR changées en cours d'image (banque fixe). Les 8 écritures se
;; suivent en un tiers de ligne : datées ensemble, à la dernière (a3 = cycles
;; 6502 écoulés, cf. rt_ppu_time).
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; Une banque changée dans le premier tiers d'une ligne vaut pour presque toute
;; cette ligne : datée 6/16 de ligne plus tôt.
CHR_LATE        equ -6

;; $ED2F / $ED4E : banques 4-7 / 0-3 = $43 (vide). Sortie : A = 4, retenue = 0.
hle_chr47_off:
    lea     42(a3),a3
    moveq   #CHR_LATE,d4
    bsr     rt_ppu_time
    move.l  #$00430043,d3
    move.l  d3,rt_chrbank+8(a6)
    move.l  d3,rt_chrbank+12(a6)
    bra.s   hle_choff
hle_chr03_off:
    lea     42(a3),a3
    moveq   #CHR_LATE,d4
    bsr     rt_ppu_time
    move.l  #$00430043,d3
    move.l  d3,rt_chrbank+0(a6)
    move.l  d3,rt_chrbank+4(a6)
hle_choff:
    st      rt_pdirty(a6)
    lea     6(a3),a3
    moveq   #4,d0
    andi.b  #$EF,ccr
    addq.w  #2,a2
    rts

;; $EB08 : CLI au début du NMI. Sur NES, le défilement et les banques CHR de
;; l'image sont toujours écrits avant sa première IRQ (ligne 44 au plus tôt). Un
;; 68000 en retard laissait l'IRQ passer devant : elle reste donc masquée
;; jusqu'à la fin de $EBBB, sauf dans un NMI abrégé ($24), qui ne les écrit pas.
hle_nmi_cli:
    tst.b   ZP+$24(a5)
    beq.s   .lm
    move.w  sr,-(sp)
    bsr     rt_cli
    move.w  (sp)+,ccr
.lm:
    jmp     LFEB09

;; $EBBB : banques 0-7 = $30-$37, puis miroir = $0580. Sortie : A = $0580 (N, Z),
;; X = $FF, Y = 0, retenue = bit 3 de $36.
hle_chr_all:
    lea     rt_chrbank(a6),a0
    moveq   #0,d4
    move.l  d4,(a0)
    move.l  d4,4(a0)
    move.l  d4,8(a0)
    move.l  d4,12(a0)
    move.l  ZP+$30(a5),d4
    movep.l d4,1(a0)
    move.l  ZP+$34(a5),d4
    movep.l d4,9(a0)
    st      rt_pdirty(a6)
    move.b  1280(a5),d0
    move.b  d0,d3
    move.w  #$9000,d4
    bsr     rt_wr_mapper
    bsr     rt_cli                     ; (cf. hle_nmi_cli)
    st      d1
    moveq   #0,d2
    .if ^^defined RT_JAGUAR
    ;; Dernières écritures PPU du NMI : la liste d'objets de l'image que le GPU
    ;; rend se prépare ici. Plus tôt, elle retardait les banques CHR au-delà de la
    ;; première IRQ de l'image (portraits de l'introduction : lettres à la place
    ;; des visages) ; après le NMI, elle manquait à la VBL suivante (niveau 2).
    bsr     PrebuildOL
    .endif
    move.b  ZP+$36(a5),d3
    lsr.b   #4,d3
    addq.w  #2,a2
    tst.b   d0
    rts

;; $EF06 : période de l'IRQ = A, puis $F008 = $76. Sortie : A = $76 (N, Z),
;; retenue = bit 3 de l'ancien A.
hle_irqset:
    lea     32(a3),a3
    move.b  d0,-1(a2)                  ; (PHA)
    move.b  d0,rt_irqlatch(a6)
    move.b  ZP+$76(a5),d0
    moveq   #7,d3
    and.b   d0,d3
    move.b  d3,rt_irqctrl(a6)
    sf      rt_irqpend(a6)
    bsr     rt_irq_changed
    lea     6(a3),a3
    move.b  rt_irqlatch(a6),d3
    lsr.b   #4,d3
    addq.w  #2,a2
    tst.b   d0
    rts

;; $C9D2 : A écrit Y fois dans $2007 (décompression des décors), puis suite en
;; $C9D8 (Y = 0). Rapide si l'adresse avance de 1 dans une seule nametable.
hle_vfill:
    moveq   #0,d5
    move.b  d2,d5
    subq.b  #1,d5                      ; Y = 0 : 256 fois
    move.w  rt_vaddr(a6),d4
    btst    #2,rt_ppuctrl(a6)
    bne.s   .ls
    cmpi.w  #$2000,d4
    bcs.s   .ls
    cmpi.w  #$3C00,d4
    bcc.s   .ls
    move.w  d4,d3
    add.w   d5,d3
    eor.w   d4,d3
    andi.w  #$FC00,d3
    bne.s   .ls
    move.w  d5,d2                      ; octets - 1
    add.w   d4,d5
    addq.w  #1,d5
    move.w  d5,rt_vaddr(a6)
    bsr     rt_nt_offset
    lea     nes_vram,a0
    adda.w  d4,a0
    move.w  d2,d5
.lf:
    move.b  d0,(a0)+
    dbra    d5,.lf
    add.w   d4,d2                      ; blocs de 64 octets modifiés (TakeSnapshot),
    lsr.w   #6,d4                      ; notés après l'écriture
    lsr.w   #6,d2
    move.l  vram_dirty,d3
.ld:
    bset    d4,d3
    addq.w  #1,d4
    cmp.w   d2,d4
    bls.s   .ld
    move.l  d3,vram_dirty
    moveq   #0,d2
    jmp     LEC9D8
.ls:
    move.b  d0,d3
    bsr     rt_wr_2007
    subq.b  #1,d2
    bne.s   .ls
    jmp     LEC9D8

;; $EE51 : banques 4-7 = A * 16 + (Y, Y+1, Y+2, Y+3) & 15. Sortie : Y += 3 (N, Z).
hle_chr47:
    move.w  sr,-(sp)                   ; retenue inchangée
    lea     38(a3),a3
    moveq   #CHR_LATE,d4
    bsr     rt_ppu_time
    st      rt_pdirty(a6)
    moveq   #$1F,d4
    and.b   d0,d4
    lsl.w   #4,d4
    lea     rt_chrbank+8(a6),a0
    moveq   #3,d5
.lc_:
    moveq   #$0F,d3
    and.b   d2,d3
    or.w    d4,d3
    move.w  d3,(a0)+
    addq.b  #1,d2
    dbra    d5,.lc_
    subq.b  #1,d2
    lea     6(a3),a3
    move.w  (sp)+,ccr
    tst.b   d2
    addq.w  #2,a2
    rts
