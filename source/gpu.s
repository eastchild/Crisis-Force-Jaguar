;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Crisis Force - Code GPU (Tom)
;; gpu.s - rendu de la PPU NES dans des bitmaps 8 bpp affichés par l'OP
;;
;; Inclus par main.s en mode .gpu (assemblé pour G_RAM, copié par InitGPU).
;;
;; À chaque VBL, le 68000 copie l'état PPU (snap_vram, snap_oam, snap_regs)
;; puis met gpu_busy à 1. Le GPU :
;;   1. met à jour le décor : pour chaque tuile des 2 nametables physiques,
;;      la clé (adresse des données CHR | palette << 30) est comparée au
;;      cache bg_cache ; seules les tuiles changées sont redessinées dans
;;      bg_plane (8 bpp, pixel = palette*4 + couleur, 0 = transparent) ;
;;      (tuiles déjà converties : copie au blitter, en parallèle du GPU) ;
;;   2. efface les sprites du rendu précédent dans les deux calques (devant /
;;      derrière le décor) et y dessine les 64 sprites de l'OAM, de 63 à 0
;;      (le sprite 0 finit au-dessus) : pixel = 16 + palette*4 + couleur ;
;;   3. écrit la liste d'objets de cette image dans ol_wbuf (gpu_ol) ;
;;   4. attend la fin de la dernière copie au blitter, remet gpu_busy à 0.
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; Variables du rendu du décor : longs de gb_vars
GB_LEFT     equ 0                      ; bandes restantes
GB_BAND     equ 1                      ; bande courante
GB_PLANE    equ 2                      ; plan de la bande
GB_CACHE    equ 3                      ; cache du plan
GB_ROW      equ 4                      ; rangée logique courante (0-59)
GB_ROWS     equ 5                      ; rangées restantes
GB_LX       equ 6                      ; colonne logique de départ
GB_TWOCOL   equ 7                      ; dernière colonne visible (0-63 ; >= 32 : 2 nametables)
GB_C0       equ 8                      ; première colonne visible
GB_NY       equ 9                      ; rangée dans la nametable (0-29)
GB_LY       equ 10                     ; rangée logique (0/1)

gpu_start:
    .if ^^defined NODRAW
    movei   #gpu_ol,r0                 ; aucun rendu : une seule liste, avec le HUD
    jump    t,(r0)
    nop
    .endif
    movei   #gpu_busy,r20
gpu_wait:
    load    (r20),r0
    cmpq    #0,r0
    jr      ne,gpu_go
    nop
    movei   #200,r1
gpu_delay:
    subq    #1,r1
    jr      ne,gpu_delay
    nop
    jr      t,gpu_wait
    nop

gpu_go:
    ;; (VRAM et OAM recopiées par le 68000 dans TakeSnapshot)
    .if ^^defined JAGDEBUG
    movei   #gpu_dbg,r1
    moveq   #1,r0
    store   r0,(r1)
    .endif

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Décor, bande par bande (snap_bands) : seules les rangées de tuiles visibles
;; dans la bande sont mises à jour, dans le plan de la bande, avec ses banques
;; CHR. Variables en RAM GPU (gb_vars) ; rangée : gpu_bg_rowdraw (retour r31).
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

gpu_bg:
    ;; blitter (au repos : attendu en fin de rendu) : registres constants des
    ;; copies de tuiles (gpu_bg_blit) ; pas (-8, +1) : le mode phrase laisse X
    ;; sur la phrase suivante à la fin de chaque ligne
    movei   #A1_BASE,r15
    movei   #(PITCH1|PIXEL8|WID256|XADDPHR),r0
    store   r0,(r15+1)                 ; A1_FLAGS
    movei   #(PITCH1|PIXEL8|WID8|XADDPHR),r0
    store   r0,(r15+10)                ; A2_FLAGS
    movei   #$0001FFF8,r0
    store   r0,(r15+4)                 ; A1_STEP
    store   r0,(r15+13)                ; A2_STEP
    moveq   #0,r0
    store   r0,(r15+2)                 ; A1_CLIP (bogue : 0 sans découpage)
    movei   #$3C,r9
    movei   #256,r10                   ; ligne du plan
    moveq   #4,r12                     ; rangée suivante du cache de tuiles - 4
    movei   #$3FF,r13
    movei   #gb_vars,r14
    movei   #snap_nbands,r0
    load    (r0),r0
    store   r0,(r14)
    movei   #snap_bands,r0
    store   r0,(r14+GB_BAND)
gpu_bg_band:
    load    (r14),r0
    cmpq    #0,r0
    movei   #gpu_sprites,r2            ; plus de bande : sprites
    jump    eq,(r2)
    subq    #1,r0
    store   r0,(r14)
    load    (r14+GB_BAND),r20          ; r20 = bande
    move    r20,r15                    ; (adressage indexé : r14/r15 seulement)
    ;; table de motifs du décor ($2000 bit 4) et banques CHR
    move    r20,r0
    addq    #B_CTRL,r0
    loadb   (r0),r7
    moveq   #$10,r0
    and     r0,r7
    shlq    #8,r7
    move    r20,r8
    addq    #B_CHR,r8
    ;; plan et cache de la bande
    load    (r15+2),r0                 ; long B_CTRL..B_PLANE : plan dans le mot bas
    shlq    #16,r0
    shrq    #16,r0
    movei   #(PLANE_BYTES>>4),r1
    mult    r0,r1
    shlq    #4,r1
    movei   #bg_planes,r2
    add     r2,r1
    store   r1,(r14+GB_PLANE)
    movei   #CACHE_BYTES,r1
    mult    r0,r1
    movei   #bg_cache,r2
    add     r2,r1
    store   r1,(r14+GB_CACHE)
    ;; rangées : de B_Y >> 3 sur ((B_Y & 7) + hauteur + 7) >> 3 rangées
    load    (r15+1),r1                 ; long B_X..B_Y : Y dans le mot bas
    shlq    #16,r1
    shrq    #16,r1                     ; Y logique
    movei   #480,r2
gpu_bg_ymod:
    cmp     r2,r1
    jr      mi,gpu_bg_yok
    nop
    jr      t,gpu_bg_ymod
    sub     r2,r1
gpu_bg_yok:
    move    r1,r3
    shrq    #3,r3                      ; première rangée (0-59)
    store   r3,(r14+GB_ROW)
    moveq   #7,r3
    and     r1,r3
    load    (r15),r4                   ; B_LINE0 << 16 | B_LINE1
    move    r4,r5
    shlq    #16,r5
    shrq    #16,r5                     ; B_LINE1
    shrq    #16,r4                     ; B_LINE0
    sub     r4,r5                      ; hauteur
    movei   #gpu_bg_nextband,r2
    jump    mi,(r2)                    ; hauteur négative : bande ignorée
    nop
    jump    eq,(r2)                    ; hauteur nulle
    nop
    add     r5,r3
    addq    #7,r3
    shrq    #3,r3                      ; nombre de rangées
    moveq   #31,r2
    cmp     r2,r3
    jr      mi,gpu_bg_rowsok           ; au plus 31 rangées
    nop
    move    r2,r3
gpu_bg_rowsok:
    store   r3,(r14+GB_ROWS)
    ;; colonne logique de départ et besoin d'une 2e nametable
    load    (r15+1),r1
    shrq    #16,r1                     ; X logique (mot haut)
    move    r1,r2
    shrq    #8,r2
    moveq   #1,r3
    and     r3,r2
    store   r2,(r14+GB_LX)
    ;; colonnes visibles (X & $FF)..(X & $FF)+255 sur 64 : première colonne,
    ;; dernière (>= 32 : suite dans l'autre nametable)
    movei   #$FF,r3
    and     r3,r1
    move    r1,r2
    shrq    #3,r2
    store   r2,(r14+GB_C0)
    movei   #255,r2
    add     r2,r1
    shrq    #3,r1
    store   r1,(r14+GB_TWOCOL)         ; dernière colonne (0-63)
gpu_bg_rowloop:
    movei   #gb_vars,r14               ; (r14 : aussi dans gpu_bg_coldraw)
    load    (r14+GB_ROWS),r0
    cmpq    #0,r0
    movei   #gpu_bg_nextband,r2
    jump    eq,(r2)
    subq    #1,r0
    store   r0,(r14+GB_ROWS)
    load    (r14+GB_ROW),r2            ; rangée logique 0-59
    move    r2,r3
    addq    #1,r3
    movei   #60,r4
    cmp     r4,r3
    jr      ne,gpu_bg_rok
    nop
    moveq   #0,r3
gpu_bg_rok:
    store   r3,(r14+GB_ROW)
    ;; rangée logique -> rangée de nametable (0-29) et rangée logique (0/1)
    moveq   #0,r3                      ; ly
    moveq   #30,r4
    cmp     r4,r2
    jr      mi,gpu_bg_ly0
    nop
    sub     r4,r2
    moveq   #1,r3
gpu_bg_ly0:
    store   r2,(r14+GB_NY)             ; rangée dans la nametable
    store   r3,(r14+GB_LY)
    load    (r14+GB_LX),r5
    load    (r14+GB_C0),r3             ; colonnes r3..r22-1
    load    (r14+GB_TWOCOL),r22
    addq    #1,r22
    movei   #33,r0
    cmp     r0,r22
    jr      mi,gpu_bg_e1
    nop
    movei   #32,r22
gpu_bg_e1:
    movei   #gpu_bg_coldraw,r6
    move    pc,r31
    jump    t,(r6)
    addqt   #6,r31
    movei   #gb_vars,r14
    load    (r14+GB_TWOCOL),r22
    movei   #32,r0
    cmp     r0,r22
    movei   #gpu_bg_rowloop,r1
    jump    mi,(r1)                    ; dernière colonne < 32 : une seule nametable
    nop
    subq    #31,r22                    ; colonnes 0..dernière-32
    moveq   #0,r3
    load    (r14+GB_LX),r5
    moveq   #1,r0
    xor     r0,r5
    movei   #gpu_bg_coldraw,r6
    move    pc,r31
    jump    t,(r6)
    addqt   #6,r31
    movei   #gpu_bg_rowloop,r1
    jump    t,(r1)
    nop
gpu_bg_nextband:
    load    (r14+GB_BAND),r0
    movei   #BAND_SIZE,r2
    add     r2,r0
    store   r0,(r14+GB_BAND)
    movei   #gpu_bg_band,r1
    jump    t,(r1)
    nop

;; Une rangée (GB_NY) de la nametable logique colonne r5 / rangée GB_LY
;; -> nametable physique (miroir) ; retour par (r31)
gpu_bg_coldraw:
    movei   #snap_regs+SR_MIRROR,r0
    loadb   (r0),r0
    load    (r14+GB_LY),r1
    cmpq    #0,r0
    jr      eq,gpu_bg_mok              ; vertical : physique = colonne
    nop
    cmpq    #1,r0
    jr      ne,gpu_bg_mu               ; écran unique : 2 -> 0, 3 -> 1 (bit 0)
    nop
    move    r1,r0                      ; horizontal : physique = rangée
gpu_bg_mu:
    move    r0,r5
gpu_bg_mok:
    move    r5,r1                      ; r1 = nametable physique (0/1)
    moveq   #1,r0
    and     r0,r1
    load    (r14+GB_NY),r2             ; r2 = rangée (0-29)
    ;; r4 = snap_vram + nt*1024
    movei   #snap_vram,r4
    move    r1,r0
    shlq    #10,r0
    add     r0,r4
    ;; r6 = plan + nt*NT_BYTES + rangée*2048
    movei   #NT_BYTES,r6
    mult    r1,r6
    load    (r14+GB_PLANE),r0
    add     r0,r6
    move    r2,r0
    shlq    #11,r0
    add     r0,r6
    ;; r5 = cache + (nt*960 + rangée*32)*4
    movei   #960,r5
    mult    r1,r5
    move    r2,r0
    shlq    #5,r0
    add     r0,r5
    shlq    #2,r5
    load    (r14+GB_CACHE),r0
    add     r0,r5
    move    r3,r0                      ; première colonne (r3) : clé r3
    shlq    #2,r0
    add     r0,r5
    .if ^^defined NOROWSIG             ; (build --norowsig : référence sans signature)
    .else
    ;; Signature de la rangée de ce plan (bg_rowsig, 64 octets : 8 longs de
    ;; tuiles, 2 d'attributs, les 4 banques CHR du décor, colonnes rendues).
    ;; Rangée inchangée depuis son dernier rendu, colonnes r3..r22-1 déjà
    ;; couvertes : rien à faire (évite ~1300 instructions par rangée).
    move    r5,r21
    sub     r0,r21                     ; début de la rangée dans le cache
    movei   #bg_cache,r0
    sub     r0,r21
    shrq    #1,r21                     ; 128 octets de clés -> 64 de signature
    movei   #bg_rowsig,r0
    add     r0,r21                     ; r21 = signature
    move    r21,r15
    load    (r15+14),r0                ; colonnes rendues : début << 16 | fin
    movei   #gpu_bg_sdiff,r20
    move    r0,r16
    shrq    #16,r16                    ; début
    shlq    #16,r0
    shrq    #16,r0                     ; fin
    cmp     r16,r3                     ; r3 - début
    jump    mi,(r20)
    nop
    cmp     r22,r0                     ; fin - r22
    jump    mi,(r20)
    nop
    ;; comparaison déroulée (skill : pas de saut par long ; deux jeux de
    ;; registres en alternance : les lectures d'une paire précèdent la
    ;; comparaison de la précédente) ; écarts cumulés dans r25
    moveq   #0,r25
    move    r2,r14
    shlq    #5,r14
    add     r4,r14                     ; 8 longs de tuiles de la rangée
    load    (r14),r16
    load    (r15),r17
    addqt   #4,r14
    addqt   #4,r15
    load    (r14),r18
    load    (r15),r19
    addqt   #4,r14
    addqt   #4,r15
    xor     r16,r17
    or      r17,r25
    load    (r14),r16
    load    (r15),r17
    addqt   #4,r14
    addqt   #4,r15
    xor     r18,r19
    or      r19,r25
    load    (r14),r18
    load    (r15),r19
    addqt   #4,r14
    addqt   #4,r15
    xor     r16,r17
    or      r17,r25
    load    (r14),r16
    load    (r15),r17
    addqt   #4,r14
    addqt   #4,r15
    xor     r18,r19
    or      r19,r25
    load    (r14),r18
    load    (r15),r19
    addqt   #4,r14
    addqt   #4,r15
    xor     r16,r17
    or      r17,r25
    load    (r14),r16
    load    (r15),r17
    addqt   #4,r14
    addqt   #4,r15
    xor     r18,r19
    or      r19,r25
    load    (r14),r18
    load    (r15),r19
    addqt   #4,r14
    addqt   #4,r15
    xor     r16,r17
    or      r17,r25
    xor     r18,r19
    or      r19,r25
    move    r2,r14
    shrq    #2,r14
    shlq    #3,r14
    movei   #$3C0,r0
    add     r0,r14
    add     r4,r14                     ; 2 longs d'attributs
    load    (r14),r16
    load    (r15),r17
    addqt   #4,r14
    addqt   #4,r15
    load    (r14),r18
    load    (r15),r19
    addqt   #4,r14
    addqt   #4,r15
    xor     r16,r17
    or      r17,r25
    xor     r18,r19
    or      r19,r25
    move    r7,r14
    shrq    #8,r14                     ; table $0000 / $1000 -> 0 / 16 octets
    add     r8,r14                     ; 4 banques CHR du décor
    load    (r14),r16
    load    (r15),r17
    addqt   #4,r14
    addqt   #4,r15
    load    (r14),r18
    load    (r15),r19
    addqt   #4,r14
    addqt   #4,r15
    xor     r16,r17
    or      r17,r25
    load    (r14),r16
    load    (r15),r17
    addqt   #4,r14
    addqt   #4,r15
    xor     r18,r19
    or      r19,r25
    load    (r14),r18
    load    (r15),r19
    addqt   #4,r14
    addqt   #4,r15
    xor     r16,r17
    or      r17,r25
    xor     r18,r19
    or      r19,r25
    cmpq    #0,r25
    jump    ne,(r20)                   ; différence : nouvelle signature
    nop
    jump    t,(r31)                    ; identique : rangée à jour
    nop
;; r19 longs (r14)+ -> (r15)+ ; retour (r30)
gpu_bg_scpy:
    load    (r14),r16
    addqt   #4,r14
    subq    #1,r19
    store   r16,(r15)
    jr      ne,gpu_bg_scpy
    addqt   #4,r15                     ; (délai)
    jump    t,(r30)
    nop
;; Rangée changée : nouvelle signature, puis vérification tuile par tuile
gpu_bg_sdiff:
    move    r21,r15
    move    r2,r14
    shlq    #5,r14
    add     r4,r14
    moveq   #8,r19
    movei   #gpu_bg_scpy,r18
    move    pc,r30
    jump    t,(r18)
    addqt   #6,r30
    move    r2,r14
    shrq    #2,r14
    shlq    #3,r14
    movei   #$3C0,r0
    add     r0,r14
    add     r4,r14
    moveq   #2,r19
    move    pc,r30
    jump    t,(r18)
    addqt   #6,r30
    move    r7,r14
    shrq    #8,r14
    add     r8,r14
    moveq   #4,r19
    move    pc,r30
    jump    t,(r18)
    addqt   #6,r30
    move    r3,r0
    shlq    #16,r0
    or      r22,r0
    store   r0,(r15)                   ; colonnes rendues (signature + 56)
    .endif
    .if ^^defined OLDTILE              ; (build --oldtile : boucle d'origine, référence)
gpu_bg_tile:
    ;; Numéro de tuile
    move    r2,r15
    shlq    #5,r15
    add     r3,r15
    add     r4,r15
    loadb   (r15),r16                  ; r16 = tuile
    ;; Attribut : $3C0 + (ty>>2)*8 + (tx>>2)
    move    r2,r15
    shrq    #2,r15
    shlq    #3,r15
    move    r3,r17
    shrq    #2,r17
    add     r17,r15
    movei   #$3C0,r17
    add     r17,r15
    add     r4,r15
    loadb   (r15),r17
    ;; décalage = ((ty & 2) << 1) | (tx & 2)
    moveq   #2,r18
    and     r2,r18
    shlq    #1,r18
    moveq   #2,r19
    and     r3,r19
    or      r19,r18
    sh      r18,r17                    ; sh : décalage à droite si positif
    moveq   #3,r18
    and     r18,r17                    ; r17 = palette
    ;; Adresse CHR : table + tuile*16 -> banque de 1 Ko
    shlq    #4,r16
    add     r7,r16
    move    r16,r18
    shrq    #10,r18
    shlq    #2,r18
    add     r8,r18
    load    (r18),r18                  ; pointeur de la banque
    and     r13,r16
    add     r18,r16                    ; r16 = données de la tuile
    ;; Clé = données | palette << 30 ; comparaison au cache
    move    r17,r18
    shlq    #30,r18
    or      r16,r18
    load    (r5),r19
    cmp     r18,r19
    movei   #gpu_bg_next,r0
    jump    eq,(r0)
    nop
    .else
    ;; Invariants de la rangée pour la boucle des tuiles : r2 = tuiles de la
    ;; rangée, r1 = attributs ($3C0 + (ty>>2)*8), gb_rs = (ty & 2) << 1
    moveq   #2,r0
    and     r2,r0
    shlq    #1,r0
    movei   #gb_rs,r18
    store   r0,(r18)
    move    r2,r1
    shrq    #2,r1
    shlq    #3,r1
    movei   #$3C0,r0
    add     r0,r1
    add     r4,r1
    shlq    #5,r2
    add     r4,r2
gpu_bg_tile:
    ;; lectures externes lancées en premier (tuile, attribut, clé en cache) :
    ;; leur latence se recouvre avec les calculs indépendants
    move    r3,r15
    add     r2,r15
    loadb   (r15),r16                  ; tuile
    move    r3,r17
    shrq    #2,r17
    add     r1,r17
    loadb   (r17),r17                  ; attribut : $3C0 + (ty>>2)*8 + (tx>>2)
    movei   #gb_rs,r18
    load    (r18),r18
    moveq   #2,r19
    and     r3,r19
    or      r19,r18                    ; décalage = ((ty & 2) << 1) | (tx & 2)
    load    (r5),r19                   ; clé en cache
    ;; adresse CHR : table + tuile*16 -> banque de 1 Ko
    shlq    #4,r16
    add     r7,r16
    move    r16,r0
    shrq    #10,r0
    shlq    #2,r0
    add     r8,r0
    load    (r0),r0                    ; pointeur de la banque
    sh      r18,r17                    ; sh : décalage à droite si positif
    moveq   #3,r18
    and     r18,r17                    ; r17 = palette
    and     r13,r16
    move    r17,r18
    shlq    #30,r18
    add     r0,r16                     ; r16 = données de la tuile
    or      r16,r18                    ; clé = données | palette << 30
    cmp     r18,r19
    movei   #gpu_bg_next,r0
    jump    eq,(r0)
    nop
    .endif
    store   r18,(r5)
    ;; Cache des tuiles converties (bg_tdata : 64 octets, rangées de 8 pixels
    ;; 8 bpp) : entrée ((données >> 4) ^ (palette << 7)) & 511, clé (même
    ;; forme que bg_cache) dans bg_ttag. Les décors animés par banque CHR
    ;; (eau...) répètent peu de tuiles : une conversion, puis des copies.
    move    r16,r19
    shrq    #4,r19
    move    r17,r0
    shlq    #7,r0
    xor     r0,r19
    movei   #511,r0
    and     r0,r19
    move    r19,r11
    shlq    #6,r11
    movei   #bg_tdata,r0
    add     r0,r11                     ; r11 = tuile convertie
    shlq    #2,r19
    movei   #bg_ttag,r0
    add     r0,r19
    load    (r19),r0
    cmp     r18,r0
    movei   #gpu_bg_blit,r0
    jump    eq,(r0)                    ; déjà convertie : copie au blitter
    nop
    ;; conversion : le blitter peut encore lire cette entrée du cache
    movei   #B_CMD,r15
gpu_bg_cwait:
    load    (r15),r0
    btst    #0,r0                      ; bit 0 : blitter au repos
    jr      eq,gpu_bg_cwait
    nop
    store   r18,(r19)
    move    r11,r21                    ; conversion dans le cache
    ;; Plans : rangées 0-3 puis 4-7 (adressage indexé : r15 seulement)
    move    r16,r15
    load    (r15),r23                  ; plan 0, rangées 0-3
    load    (r15+2),r24                ; plan 1, rangées 0-3 (octets 8-11)
    load    (r15+1),r29                ; plan 0, rangées 4-7
    load    (r15+3),r30                ; plan 1, rangées 4-7
    ;; Tables (RAM GPU) de cette palette : gpu_bgt + palette * 128, plan 0
    ;; (r14) puis plan 1 (r15 = r14 + 64)
    move    r17,r14
    shlq    #7,r14
    movei   #gpu_bgt,r0
    add     r0,r14
    move    r14,r15
    addq    #32,r15
    addq    #32,r15
    movei   #gpu_bg_rows,r27
    move    pc,r26
    jump    t,(r27)
    addqt   #6,r26                     ; retour après le saut (délai)
    move    r29,r23
    move    r30,r24
    move    pc,r26
    jump    t,(r27)
    addqt   #6,r26
    ;; Le blitter ne doit partir qu'une fois la dernière rangée écrite en RAM :
    ;; relue (les accès externes du GPU se font dans l'ordre)
    subq    #4,r21
    load    (r21),r0
    or      r0,r0
;; Tuile convertie (r11) -> plan, au blitter (skill : copies au blitter ;
;; le GPU calcule la tuile suivante pendant la copie). Registres constants
;; posés par gpu_bg : A1 = plan (8 bpp, largeur 256), A2 = tuile (largeur 8),
;; mode phrase, pas (-8, +1) ; ici les pointeurs et B_COUNT (8 x 8 pixels).
gpu_bg_blit:
    movei   #A1_BASE,r15
    move    r3,r14
    shlq    #3,r14
    add     r6,r14                     ; destination : plan + colonne * 8
    moveq   #0,r0
    movei   #$00080008,r16             ; B_COUNT : 8 lignes de 8 pixels
    movei   #(SRCEN|UPDA1|UPDA2|LFU_REPLACE),r17
gpu_bg_bwait:
    load    (r15+14),r19               ; B_CMD : bit 0 = au repos
    btst    #0,r19
    jr      eq,gpu_bg_bwait
    nop
    store   r14,(r15)                  ; A1_BASE
    store   r0,(r15+3)                 ; A1_PIXEL
    store   r0,(r15+6)                 ; A1_FPIXEL
    store   r11,(r15+9)                ; A2_BASE
    store   r0,(r15+12)                ; A2_PIXEL
    store   r16,(r15+15)               ; B_COUNT
    store   r17,(r15+14)               ; B_CMD (en dernier : départ)
gpu_bg_next:
    addq    #1,r3
    addq    #4,r5
    cmp     r22,r3                     ; colonne de fin (exclue)
    movei   #gpu_bg_tile,r0
    jump    ne,(r0)
    nop
    jump    t,(r31)
    nop

;; 4 rangées d'une tuile : r23 = plan 0 (rangée k dans l'octet haut), r24 = plan 1
;; r21 = destination (avance de 4 lignes), r14 / r15 = tables de la palette
;; en RAM GPU (gpu_bgt : quartet du plan -> 4 pixels ; pixel = OU des deux
;; plans), r9 = $3C, r12 = 4 (rangée suivante du cache - 4), r26 = retour
gpu_bg_rows:
    moveq   #4,r25
    movei   #gpu_bg_row1,r20
gpu_bg_row1:
    rorq    #24,r23                    ; octet suivant en bas
    rorq    #24,r24
    ;; index * 4 : quartets hauts (pixels 0-3) = bits 7-4 >> 2, bas << 2
    ;; (les 4 lectures à la suite : leur latence se recouvre)
    move    r23,r17
    move    r24,r18
    move    r23,r19
    move    r24,r16
    shrq    #2,r17
    shrq    #2,r18
    shlq    #2,r19
    shlq    #2,r16
    and     r9,r17
    and     r9,r18
    and     r9,r19
    and     r9,r16
    load    (r14+r17),r17
    load    (r15+r18),r18
    load    (r14+r19),r19
    load    (r15+r16),r16
    or      r18,r17
    or      r16,r19
    store   r17,(r21)
    addq    #4,r21
    store   r19,(r21)
    subq    #1,r25
    jump    ne,(r20)
    add     r12,r21                    ; ligne suivante (délai)
    jump    t,(r26)
    nop

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Sprites
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

gpu_sprites:
    .if ^^defined JAGDEBUG
    movei   #gpu_dbg,r1
    moveq   #2,r0
    store   r0,(r1)
    .endif
    ;; Effacement des sprites dessinés la dernière fois dans ces deux calques
    ;; (rectangles notés au dessin : bien moins d'écritures qu'un effacement
    ;; complet au blitter)
    movei   #snap_front,r0
    load    (r0),r1
    movei   #gs_logf,r29
    movei   #gpu_clear_rects,r2
    move    pc,r26
    jump    t,(r2)
    addq    #6,r26
    movei   #snap_behind,r0
    load    (r0),r1
    movei   #gs_logb,r29
    movei   #gpu_clear_rects,r2
    move    pc,r26
    jump    t,(r2)
    addq    #6,r26
    .if ^^defined JAGDEBUG
    movei   #gpu_dbg,r1
    moveq   #3,r0
    store   r0,(r1)
    .endif
    ;; Priorité NES entre sprites : un sprite « derrière » de plus petit indice
    ;; masque aussi les sprites « devant » (le décor opaque passe devant les
    ;; deux) -> ses pixels effacent le calque devant (écart gs_delta)
    movei   #snap_front,r0
    load    (r0),r1
    movei   #snap_behind,r0
    load    (r0),r2
    sub     r2,r1
    movei   #gs_delta,r0
    store   r1,(r0)
    ;; Paramètres
    movei   #snap_regs+SR_CTRL,r0
    loadb   (r0),r7                    ; $2000
    ;; Banques CHR des sprites par bande (le jeu les change en cours d'image,
    ;; ex. intro : banque vide sous la ligne 172) : table (fin de bande,
    ;; pointeurs CHR de la bande) dans gs_bandtab
    movei   #snap_nbands,r0
    load    (r0),r1
    movei   #snap_bands,r2
    movei   #gs_bandtab,r3
    movei   #$FFFF,r4
    movei   #BAND_SIZE,r5
gsb_build:
    load    (r2),r0                    ; B_LINE0 << 16 | B_LINE1
    and     r4,r0
    subq    #1,r1
    jr      ne,gsb_notlast
    nop
    move    r4,r0                      ; dernière bande : jusqu'au bout
gsb_notlast:
    store   r0,(r3)
    addq    #4,r3
    move    r2,r0
    addq    #B_CHR,r0
    store   r0,(r3)
    addq    #4,r3
    cmpq    #0,r1
    jr      ne,gsb_build
    add     r5,r2                      ; (délai) bande suivante
    movei   #gpu_revnib,r9
    moveq   #$0F,r10
    movei   #$3FF,r13
    movei   #snap_oam+252,r4           ; sprite 63
    moveq   #0,r5
    bset    #6,r5                      ; 64 sprites
gpu_spr_loop:
    load    (r4),r1                    ; y | tuile | attr | x
    move    r1,r11
    shrq    #8,r11
    movei   #$FF,r0
    and     r0,r11                     ; attributs
    move    r1,r2
    shrq    #24,r2                     ; y
    btst    #4,r11                     ; morceau au bord haut (Y négatif, rt_wr_4014)
    jr      ne,gpu_spr_yneg
    nop
    movei   #$EF,r0
    cmp     r0,r2
    movei   #gpu_spr_next,r0
    jump    cc,(r0)                    ; y >= $EF (pas de retenue : y - $EF >= 0)
    nop
    jr      t,gpu_spr_yok
    nop
gpu_spr_yneg:
    movei   #256,r0
    sub     r0,r2                      ; y - 256
gpu_spr_yok:
    move    r1,r3
    shrq    #16,r3
    movei   #$FF,r0
    and     r0,r3                      ; tuile
    and     r0,r1                      ; x
    btst    #3,r11                     ; morceau au bord gauche (X négatif)
    jr      eq,gpu_spr_xok
    nop
    movei   #256,r0
    sub     r0,r1                      ; x - 256
gpu_spr_xok:
    ;; Calque : bit 5 = derrière le décor
    movei   #snap_front,r0
    movei   #gs_logf,r29
    btst    #5,r11
    jr      eq,gpu_spr_lay
    nop
    movei   #snap_behind,r0
    movei   #gs_logb,r29
gpu_spr_lay:
    load    (r0),r14                   ; calque
    ;; Rectangle noté pour l'effacement : bit 31 = 8x16, ligne y+1, x
    ;; (ramenés à 0 pour les morceaux au bord : effacer plus large est sans effet)
    load    (r29),r30
    move    r2,r15
    addq    #1,r15
    jr      pl,gpu_spr_lg1
    nop
    moveq   #0,r15
gpu_spr_lg1:
    shlq    #16,r15
    move    r1,r0
    cmpq    #0,r0
    jr      pl,gpu_spr_lg2
    nop
    moveq   #0,r0
gpu_spr_lg2:
    or      r0,r15
    btst    #5,r7
    jr      eq,gpu_spr_log8
    nop
    bset    #31,r15
gpu_spr_log8:
    store   r15,(r30)
    addq    #4,r30
    store   r30,(r29)
    ;; r29 = écart vers le calque devant pour un sprite « derrière », 0 sinon
    moveq   #0,r29
    btst    #5,r11
    jr      eq,gpu_spr_front
    nop
    movei   #gs_delta,r29
    load    (r29),r29
gpu_spr_front:
    ;; Hauteur, table et première tuile
    moveq   #8,r12                     ; hauteur
    btst    #5,r7
    jr      eq,gpu_spr_8x8
    nop
    moveq   #16,r12
    moveq   #1,r15
    and     r3,r15
    shlq    #12,r15                    ; table = (tuile & 1) * $1000
    moveq   #1,r0
    not     r0
    and     r0,r3                      ; tuile paire
    jr      t,gpu_spr_tab
    nop
gpu_spr_8x8:
    moveq   #8,r15
    and     r7,r15
    shlq    #9,r15                     ; bit 3 de $2000 -> $1000
gpu_spr_tab:
    shlq    #4,r3
    add     r15,r3                     ; r3 = adresse CHR de la première tuile
    ;; Couleur de base : 16 + palette*4 ; tables de conversion de cette palette
    ;; (gpu_bgt + palette*128 : plan 0, plan 1 = +64) pour les rangées entières
    moveq   #3,r16
    and     r11,r16
    move    r16,r26
    shlq    #7,r26
    movei   #gpu_bgt,r0
    add     r0,r26
    shlq    #2,r16
    addq    #16,r16
    ;; Ligne écran de départ : y + 1
    addq    #1,r2
    moveq   #0,r6                      ; rangée r dans le sprite
    movei   #gs_bandtab,r31            ; bande courante (les lignes du sprite croissent)
gpu_spr_row:
    ;; Ligne écran y+1+r : < 0 (morceau au bord haut) -> rangée suivante ; < 240
    move    r2,r17
    add     r6,r17
    movei   #gpu_spr_rownext,r0
    jump    mi,(r0)
    nop
    movei   #240,r0
    cmp     r0,r17
    movei   #gpu_spr_next,r0
    jump    cc,(r0)                    ; hors écran : sprite terminé
    nop
    ;; Rangée source : miroir vertical -> h-1-r
    move    r6,r18
    btst    #7,r11
    jr      eq,gpu_spr_nov
    nop
    move    r12,r18
    subq    #1,r18
    sub     r6,r18
gpu_spr_nov:
    ;; r8 = pointeurs CHR de la bande qui contient la ligne r17 (recherche
    ;; reprise à la bande de la rangée précédente)
    move    r31,r19
gsb_find:
    load    (r19),r0
    cmp     r0,r17
    jr      cs,gsb_found               ; ligne < fin de bande
    nop
    jr      t,gsb_find
    addq    #8,r19                     ; (délai)
gsb_found:
    move    r19,r31
    addq    #4,r19
    load    (r19),r8
    ;; adresse = base + (rangée>>3)*16 + (rangée&7)
    move    r18,r19
    shrq    #3,r19
    shlq    #4,r19
    moveq   #7,r0
    and     r0,r18
    add     r19,r18
    add     r3,r18
    move    r18,r19
    shrq    #10,r19
    shlq    #2,r19
    add     r8,r19
    load    (r19),r19
    and     r13,r18
    add     r19,r18
    loadb   (r18),r21                  ; plan 0
    addq    #8,r18
    loadb   (r18),r22                  ; plan 1
    move    r21,r0
    or      r22,r0
    movei   #gpu_spr_rownext,r19
    cmpq    #0,r0
    jump    eq,(r19)
    nop
    ;; Miroir horizontal : inversion des bits des deux plans
    btst    #6,r11
    jr      eq,gpu_spr_nohf
    nop
    move    r21,r0
    movei   #gpu_rev8,r19
    move    pc,r25
    jump    t,(r19)
    addq    #6,r25
    move    r0,r21
    move    r22,r0
    move    pc,r25
    jump    t,(r19)
    addq    #6,r25
    move    r0,r22
gpu_spr_nohf:
    ;; Destination : calque + ligne*256 + x
    move    r17,r23
    shlq    #8,r23
    add     r14,r23
    add     r1,r23
    ;; Rangée entière (sprite devant le décor, x dans 0..248) : 8 pixels par
    ;; les tables en RAM GPU, fusionnés au calque en 2 ou 3 longs (au lieu de
    ;; 8 storeb) ; sinon pixel par pixel (gpu_spr_slow)
    cmpq    #0,r29
    movei   #gpu_spr_slow,r15
    jump    ne,(r15)                   ; sprite derrière : masque du calque devant
    nop
    movei   #248,r0
    cmp     r0,r1                      ; x - 248 (x < 0 : très grand en non signé)
    jump    hi,(r15)
    nop
    move    r21,r24
    shrq    #4,r24
    shlq    #2,r24                     ; quartet haut du plan 0 (x4)
    move    r22,r25
    shrq    #4,r25
    shlq    #2,r25                     ; quartet haut du plan 1
    move    r21,r18
    and     r10,r18
    shlq    #2,r18                     ; quartet bas du plan 0
    move    r22,r19
    and     r10,r19
    shlq    #2,r19                     ; quartet bas du plan 1
    movei   #gpu_smask,r15
    move    r24,r0
    or      r25,r0
    add     r15,r0
    load    (r0),r27                   ; masque des pixels 0-3 ($FF si non nul)
    move    r18,r0
    or      r19,r0
    add     r15,r0
    load    (r0),r30                   ; masque des pixels 4-7
    move    r26,r20
    addq    #32,r20
    addq    #32,r20                    ; tables du plan 1
    add     r26,r24
    add     r20,r25
    add     r26,r18
    add     r20,r19
    load    (r24),r24
    load    (r25),r25
    load    (r18),r18
    load    (r19),r19
    or      r25,r24                    ; pixels 0-3 : couleur | palette << 2
    or      r19,r18                    ; pixels 4-7
    movei   #$10101010,r0
    move    r27,r15
    and     r0,r15
    or      r15,r24                    ; + 16 (palettes des sprites) si non nul
    move    r30,r15
    and     r0,r15
    or      r15,r18
    moveq   #3,r0
    and     r23,r0                     ; x & 3
    movei   #gpu_spr_mis,r15
    jump    ne,(r15)
    nop
    load    (r23),r19                  ; aligné : 2 longs
    move    r27,r15
    not     r15
    and     r15,r19
    or      r24,r19
    store   r19,(r23)
    addq    #4,r23
    load    (r23),r19
    move    r30,r15
    not     r15
    and     r15,r19
    or      r18,r19
    store   r19,(r23)
    movei   #gpu_spr_rownext,r0
    jump    t,(r0)
    nop
gpu_spr_mis:
    ;; non aligné : 3 longs, décalés de b = (x & 3) * 8 bits
    sub     r0,r23                     ; adresse alignée
    shlq    #3,r0                      ; b
    move    r0,r25
    subq    #32,r25                    ; b - 32 : décalage à gauche de 32 - b
    move    r24,r19
    sh      r0,r19                     ; pixels : haut >> b
    move    r27,r15
    sh      r0,r15                     ; masque
    load    (r23),r21
    not     r15
    and     r15,r21
    or      r19,r21
    store   r21,(r23)
    addq    #4,r23
    move    r24,r19
    sh      r25,r19
    move    r18,r21
    sh      r0,r21
    or      r21,r19                    ; (haut << (32 - b)) | (bas >> b)
    move    r27,r15
    sh      r25,r15
    move    r30,r21
    sh      r0,r21
    or      r21,r15
    load    (r23),r21
    not     r15
    and     r15,r21
    or      r19,r21
    store   r21,(r23)
    addq    #4,r23
    move    r18,r19
    sh      r25,r19                    ; bas << (32 - b)
    move    r30,r15
    sh      r25,r15
    load    (r23),r21
    not     r15
    and     r15,r21
    or      r19,r21
    store   r21,(r23)
    movei   #gpu_spr_rownext,r0
    jump    t,(r0)
    nop
gpu_spr_slow:
    move    r1,r24                     ; x courant
    moveq   #8,r25
    movei   #256,r27
    movei   #gpu_spr_px,r20
gpu_spr_px:
    move    r21,r0
    shrq    #7,r0
    moveq   #1,r19
    and     r19,r0
    move    r22,r19
    shrq    #6,r19
    moveq   #2,r15
    and     r15,r19
    or      r19,r0                     ; couleur 0-3
    shlq    #1,r21
    shlq    #1,r22
    cmpq    #0,r0
    jr      eq,gpu_spr_skip
    cmp     r27,r24                    ; (délai) x < 256 ?
    jr      cc,gpu_spr_skip
    add     r16,r0                     ; (délai)
    storeb  r0,(r23)
    cmpq    #0,r29
    jr      eq,gpu_spr_skip
    move    r23,r30                    ; (délai)
    add     r29,r30
    moveq   #0,r19
    storeb  r19,(r30)                  ; pixel transparent dans le calque devant
gpu_spr_skip:
    addq    #1,r23
    subq    #1,r25
    jump    ne,(r20)
    addq    #1,r24                     ; (délai)
gpu_spr_rownext:
    addq    #1,r6
    cmp     r12,r6
    movei   #gpu_spr_row,r0
    jump    ne,(r0)
    nop
gpu_spr_next:
    subq    #4,r4
    subq    #1,r5
    movei   #gpu_spr_loop,r0
    jump    ne,(r0)
    nop
    ;; Fin des listes de rectangles des deux calques
    movei   #gs_logf,r0
    load    (r0),r1
    addq    #4,r0
    load    (r0),r2
    store   r1,(r2)
    movei   #gs_logb,r0
    load    (r0),r1
    addq    #4,r0
    load    (r0),r2
    store   r1,(r2)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Liste d'objets de l'image rendue, dans le tampon maître libre (ol_wbuf) :
;; sprites derrière, décor (par bande, jusqu'à 4 morceaux selon le défilement),
;; sprites devant, puis les objets fixes de ol_tail et STOP. Les deux branches
;; de tête sont déjà dans le tampon (InitObjectLists). Le 68000 l'affiche à la
;; VBL (jag_vbl, RefreshOL).
;; r15 = objet suivant, r16 = son adresse dans ObjectList (phrases : LINK),
;; r17 = a_ypos, r18 = a_xpos, r19 = PITCH | DWIDTH | DEPTH, r23 = $FFF,
;; r24 = $2001, r25 = tampon, r27 = gol_obj
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

gpu_ol:
    movei   #ol_wbuf,r0
    load    (r0),r15
    move    r15,r25
    addq    #16,r15
    movei   #ObjectList+16,r16
    shrq    #3,r16
    movei   #a_ypos,r0
    loadw   (r0),r17
    movei   #a_xpos,r0
    loadw   (r0),r18
    movei   #(NES_PITCH_PHRASES<<18)|(1<<15)|O_DEPTH8,r19
    movei   #$FFF,r23
    movei   #snap_regs+SR_MASK,r0
    loadb   (r0),r24
    movei   #gol_obj,r27
    movei   #gs_logb,r0
    movei   #snap_behind,r1
    movei   #gol_layer,r7
    move    pc,r30
    jump    t,(r7)
    addqt   #6,r30
    ;; Décor : une série d'objets par bande
    movei   #gol_front,r0
    btst    #3,r24
    jump    eq,(r0)
    nop
    movei   #snap_nbands,r0
    load    (r0),r20
    movei   #snap_bands-BAND_SIZE,r21
    movei   #snap_regs+SR_MIRROR,r0
    loadb   (r0),r22
    movei   #gol_band,r29
;; Bande r21 : lignes [B_LINE0, B_LINE1) de l'écran, origine (B_X, B_Y) dans
;; l'espace logique 512x480 des 4 nametables ; découpée en morceaux qui
;; appartiennent chacun à une nametable physique du plan B_PLANE
gol_band:
    movei   #BAND_SIZE,r0
    add     r0,r21
    movei   #gol_front,r0
    subq    #1,r20
    jump    mi,(r0)                    ; plus de bande
    nop
    move    r21,r14
    load    (r14),r12
    move    r12,r11
    shrq    #16,r11                    ; r11 = ligne de l'écran
    shlq    #16,r12
    shrq    #16,r12
    sub     r11,r12                    ; r12 = lignes restantes
    jump    mi,(r29)
    nop
    jump    eq,(r29)
    nop
    ;; banques du décor toutes vides ($43, tuiles transparentes) : rien à afficher
    load    (r14+2),r0                 ; B_CTRL (octet haut) .. B_PLANE (mot bas)
    move    r21,r6
    addq    #B_CHR,r6
    btst    #28,r0                     ; table du fond : banques 0-3 ou 4-7
    jr      eq,gol_bt
    nop
    addq    #16,r6
gol_bt:
    movei   #chr_rom+(CHR_EMPTY*1024),r1
    moveq   #4,r3
gol_be:
    load    (r6),r7
    addq    #4,r6
    cmp     r1,r7
    jr      ne,gol_draw
    subq    #1,r3                      ; (délai)
    jr      ne,gol_be
    nop
    jump    t,(r29)
    nop
gol_draw:
    shlq    #16,r0
    shrq    #16,r0
    movei   #(PLANE_BYTES>>4),r13
    mult    r0,r13
    shlq    #4,r13
    movei   #bg_planes,r1
    add     r1,r13                     ; r13 = plan de la bande
    load    (r14+1),r6                 ; B_X, B_Y
    move    r6,r7
    shlq    #16,r6
    shrq    #16,r6                     ; r6 = Y logique
    shrq    #16,r7                     ; r7 = X logique
    movei   #480,r1
gol_ym:
    cmp     r1,r6
    jr      mi,gol_yok
    nop
    jr      t,gol_ym
    sub     r1,r6
gol_yok:
    ;; r8 / r14 = images des nametables de gauche / de droite selon le miroir :
    ;; 0 vertical, 1 horizontal (par morceau, plus bas), 2 / 3 écran unique
    move    r13,r8
    move    r13,r14
    movei   #NT_BYTES,r1
    cmpq    #0,r22
    jr      ne,gol_m1
    nop
    btst    #8,r7
    jr      ne,gol_ml
    nop
    jr      t,gol_mok
    add     r1,r14
gol_m1:
    cmpq    #3,r22
    jr      ne,gol_mok
    nop
    add     r1,r14
gol_ml:
    add     r1,r8
gol_mok:
    shlq    #24,r7
    shrq    #24,r7
gol_piece:
    ;; morceau vertical : jusqu'à la prochaine frontière de nametable (240/480)
    movei   #240,r10
    move    r10,r26                    ; r26 = Y du morceau suivant
    cmp     r10,r6
    jr      mi,gol_r0
    nop
    sub     r10,r6
    moveq   #0,r26
gol_r0:
    cmpq    #1,r22
    jr      ne,gol_mh
    nop
    move    r13,r8                     ; miroir horizontal : selon la rangée
    cmpq    #0,r26
    jr      ne,gol_m0
    nop
    movei   #NT_BYTES,r0
    add     r0,r8
gol_m0:
    move    r8,r14
gol_mh:
    sub     r6,r10
    cmp     r12,r10
    jr      mi,gol_h
    nop
    move    r12,r10                    ; r10 = hauteur du morceau
gol_h:
    shlq    #8,r6
    ;; morceau gauche : colonnes x..255. L'OP ne commence qu'à une paire de pixels
    ;; (bit 0 de FIRSTPIX ignoré sans mise à l'échelle) : X impair -> un pixel
    ;; de plus, dans la marge à gauche
    move    r8,r0
    add     r6,r0
    move    r7,r5
    shrq    #3,r5
    moveq   #0,r4
    addq    #32,r4
    sub     r5,r4                      ; phrases
    shlq    #3,r5
    add     r5,r0
    move    r11,r1
    move    r10,r2
    moveq   #1,r3
    and     r7,r3
    neg     r3                         ; x = -1 ou 0
    moveq   #6,r5
    and     r7,r5                      ; premier pixel
    move    pc,r31
    jump    t,(r27)
    addqt   #6,r31
    ;; morceau droit : colonnes 0..x-1 de la nametable voisine
    movei   #gol_noright,r0
    cmpq    #0,r7
    jump    eq,(r0)
    nop
    move    r14,r0
    add     r6,r0
    move    r11,r1
    move    r10,r2
    movei   #256,r3
    sub     r7,r3
    move    r7,r4
    addq    #7,r4
    shrq    #3,r4
    moveq   #0,r5
    move    pc,r31
    jump    t,(r27)
    addqt   #6,r31
gol_noright:
    add     r10,r11
    move    r26,r6
    movei   #gol_piece,r0
    sub     r10,r12
    jump    ne,(r0)
    nop
    jump    t,(r29)
    nop
gol_front:
    movei   #gs_logf,r0
    movei   #snap_front,r1
    movei   #gol_layer,r7
    move    pc,r30
    jump    t,(r7)
    addqt   #6,r30
    ;; Objets fixes : il n'y manque que LINK ; STOP en dernier
    movei   #ol_tail,r14
    movei   #gol_tail,r6
    movei   #gol_stop,r7
gol_tail:
    load    (r14),r0
    load    (r14+1),r1
    cmpq    #4,r1
    jump    eq,(r7)
    nop
    load    (r14+2),r2
    load    (r14+3),r3
    addq    #16,r14
    addq    #2,r16
    move    r16,r4
    shrq    #8,r4
    or      r4,r0
    move    r16,r4
    shlq    #24,r4
    or      r4,r1
    store   r0,(r15)
    store   r1,(r15+1)
    or      r2,r2                      ; (bogue du scoreboard, store indexé)
    store   r2,(r15+2)
    or      r3,r3
    store   r3,(r15+3)
    jump    t,(r6)
    addqt   #16,r15
gol_stop:
    or      r0,r0
    store   r0,(r15)
    store   r1,(r15+1)
    sub     r25,r15
    subq    #16,r15
    shrq    #4,r15
    movei   #ol_wcount,r0
    store   r15,(r0)                   ; nombre d'objets bitmap
    .if ^^defined JAGDEBUG
    movei   #gpu_dbg,r1
    moveq   #4,r0
    store   r0,(r1)
    .endif
    ;; dernière copie de tuile au blitter finie avant de rendre la main
    movei   #B_CMD,r1
gpu_end_bwait:
    load    (r1),r0
    btst    #0,r0
    jr      eq,gpu_end_bwait
    nop
    .if ^^defined PERFHUD
    movei   #VC,r1                     ; fin du rendu (demi-ligne) pour le HUD
    loadw   (r1),r0
    movei   #gpu_end_vc,r1
    store   r0,(r1)
    .endif
    moveq   #0,r0
    movei   #gpu_busy,r20
    store   r0,(r20)
    movei   #gpu_wait,r0
    jump    t,(r0)
    nop

;; Calque de sprites (r1) limité aux lignes occupées d'après sa liste de
;; rectangles (r0 = gs_logf / gs_logb) : l'OP, prioritaire sur le 68000, ne lit
;; pas de lignes vides. Calque vide ou masqué ($2001 bit 4) : pas d'objet.
;; Retour par r30.
gol_layer:
    btst    #4,r24
    jump    eq,(r30)
    nop
    load    (r0),r2                    ; fin de la liste (prochaine entrée)
    addq    #4,r0
    load    (r0),r3                    ; &spr_end[calque]
    movei   #spr_end,r4
    sub     r4,r3
    shlq    #6,r3                      ; calque * 256
    movei   #spr_lists,r4
    add     r4,r3                      ; début de la liste
    movei   #240,r5                    ; première ligne
    moveq   #0,r6                      ; ligne de fin
    movei   #gse_loop,r11
    movei   #gse_done,r12
gse_loop:
    cmp     r2,r3
    jump    eq,(r12)
    nop
    load    (r3),r7                    ; bit 31 = 8x16, bits 16-23 = ligne
    addqt   #4,r3
    move    r7,r8
    shlq    #8,r8
    shrq    #24,r8                     ; ligne
    moveq   #8,r9
    btst    #31,r7
    jr      eq,gse_h8
    nop
    moveq   #16,r9
gse_h8:
    cmp     r5,r8                      ; ligne - première
    jr      pl,gse_m1
    add     r8,r9                      ; (délai) ligne de fin du sprite
    move    r8,r5
gse_m1:
    cmp     r9,r6                      ; fin - fin du sprite
    jump    pl,(r11)
    nop
    jump    t,(r11)
    move    r9,r6                      ; (délai)
gse_done:
    movei   #240,r8
    cmp     r8,r6
    jr      mi,gse_ok
    nop
    move    r8,r6
gse_ok:
    move    r6,r2
    sub     r5,r2                      ; hauteur
    jump    mi,(r30)
    nop
    jump    eq,(r30)
    nop
    load    (r1),r0
    move    r5,r1
    shlq    #8,r5
    add     r5,r0
    moveq   #0,r3
    moveq   #0,r4
    addq    #32,r4
    moveq   #0,r5
    move    r30,r31                    ; (suite : gol_obj, retour à l'appelant)

;; Objet bitmap 8 bpp : r0 = données, r1 / r2 = ligne et hauteur, r3 = x dans
;; l'image NES, r4 = largeur en phrases, r5 = premier pixel (pair).
;; Détruit r0-r5, r9 ; retour par r31.
gol_obj:
    ;; Phrase 1 : DATA(43-63) LINK(24-42) HEIGHT(14-23) YPOS(3-13) TYPE=0
    addq    #2,r16
    shlq    #8,r0
    move    r16,r9
    shrq    #8,r9
    or      r9,r0
    store   r0,(r15)
    move    r16,r9
    shlq    #24,r9
    shlq    #14,r2
    or      r2,r9
    shlq    #1,r1                      ; demi-lignes
    add     r17,r1
    shlq    #3,r1
    or      r1,r9
    store   r9,(r15+1)
    ;; Phrase 2 : FIRSTPIX(49-54) RELEASE(48) TRANS(47) INDEX(38-44) IWIDTH(28-37)
    ;; DWIDTH(18-27) PITCH(15-17) DEPTH(12-14) XPOS(0-11). RELEASE : le bus est
    ;; rendu entre les lectures de l'OP
    shlq    #20,r5                     ; (pixels 8 bits : x8)
    bset    #16,r5
    bset    #15,r5
    move    r4,r9
    shrq    #4,r9
    or      r9,r5
    store   r5,(r15+2)
    shlq    #28,r4
    or      r19,r4
    add     r18,r3
    and     r23,r3
    or      r3,r4
    store   r4,(r15+3)
    jump    t,(r31)
    addqt   #16,r15                    ; (délai)

;; Effacement des rectangles notés lors du dernier dessin dans le calque r1 ;
;; r29 = gs_logf / gs_logb (prépare la liste de ce calque pour le dessin).
;; Retour par r26.
gpu_clear_rects:
    ;; index du calque : tampons de NT_BYTES (61440) octets à la suite ; + 16384
    ;; pour que >> 16 suffise
    move    r1,r2
    movei   #spr_front0-16384,r0
    sub     r0,r2
    shrq    #16,r2
    move    r2,r3
    shlq    #8,r3
    movei   #spr_lists,r0
    add     r0,r3                      ; r3 = début de la liste
    move    r2,r4
    shlq    #2,r4
    movei   #spr_end,r0
    add     r0,r4                      ; r4 = emplacement de sa fin
    store   r3,(r29)                   ; le dessin repart du début de la liste
    addq    #4,r29
    store   r4,(r29)
    load    (r4),r5                    ; fin de la liste du dernier dessin
    movei   #240,r6
    movei   #255,r7
    moveq   #0,r17
    movei   #256,r19
    movei   #gcr_entry,r8
    movei   #gcr_row,r9
gcr_entry:
    cmp     r5,r3
    jr      ne,gcr_e1
    nop
    jump    t,(r26)
    nop
gcr_e1:
    load    (r3),r10
    addq    #4,r3
    move    r10,r11
    shlq    #24,r11
    shrq    #24,r11                    ; x
    move    r10,r12
    shlq    #8,r12
    shrq    #24,r12                    ; première ligne
    moveq   #8,r13                     ; hauteur
    btst    #31,r10
    jr      eq,gcr_h8
    nop
    moveq   #16,r13
gcr_h8:
    ;; mots longs : (min(x+7, 255) >> 2) - (x >> 2) + 1
    move    r11,r14
    addq    #7,r14
    cmp     r7,r14
    jr      mi,gcr_w
    nop
    move    r7,r14
gcr_w:
    shrq    #2,r14
    move    r11,r15
    shrq    #2,r15
    sub     r15,r14
    addq    #1,r14
    ;; adresse : calque + ligne*256 + (x & ~3)
    move    r12,r16
    shlq    #8,r16
    add     r1,r16
    shlq    #2,r15
    add     r15,r16
gcr_row:
    cmp     r6,r12
    jump    cc,(r8)                    ; ligne >= 240 : entrée suivante
    nop
    move    r16,r18
    store   r17,(r18)
    addq    #4,r18
    store   r17,(r18)
    cmpq    #3,r14
    jr      ne,gcr_r2
    addq    #4,r18                     ; (délai)
    store   r17,(r18)
gcr_r2:
    add     r19,r16
    addq    #1,r12
    subq    #1,r13
    jump    ne,(r9)
    nop
    jump    t,(r8)
    nop

;; r0 = octet -> r0 = octet aux bits inversés (r9 = table des quartets inversés)
gpu_rev8:
    move    r0,r15
    and     r10,r15
    shlq    #2,r15
    add     r9,r15
    load    (r15),r15                  ; inverse du quartet bas -> quartet haut
    shlq    #4,r15
    shrq    #4,r0
    and     r10,r0
    shlq    #2,r0
    add     r9,r0
    load    (r0),r0
    or      r15,r0
    jump    t,(r25)
    nop

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;; Tables (RAM GPU)
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

    .long
;; Rectangles des sprites dessinés, par calque (devant 0/1, derrière 0/1)
gs_bandtab: dcb.l   2*MAX_BANDS,0      ; (fin de bande, pointeurs CHR) par bande
gs_delta:   dc.l    0                  ; calque devant - calque derrière
gs_logf:    dc.l    0                  ; prochaine entrée de la liste du calque devant
gs_endf:    dc.l    0                  ; emplacement de fin de cette liste (spr_end)
gs_logb:    dc.l    0
gs_endb:    dc.l    0
spr_end:    dc.l    spr_lists,spr_lists+256,spr_lists+512,spr_lists+768
;; Rendu du décor : par palette p (128 octets), quartet b3..b0 d'un plan
;; -> 4 pixels (b3 = pixel de gauche = octet fort) : plan 0 = 1 | p*4,
;; plan 1 = 2 | p*4 ; pixel = OU des deux (couleur 0 -> 0)
gpu_bgt:
    dc.l    $00000000,$00000001,$00000100,$00000101,$00010000,$00010001,$00010100,$00010101
    dc.l    $01000000,$01000001,$01000100,$01000101,$01010000,$01010001,$01010100,$01010101
    dc.l    $00000000,$00000002,$00000200,$00000202,$00020000,$00020002,$00020200,$00020202
    dc.l    $02000000,$02000002,$02000200,$02000202,$02020000,$02020002,$02020200,$02020202
    dc.l    $00000000,$00000005,$00000500,$00000505,$00050000,$00050005,$00050500,$00050505
    dc.l    $05000000,$05000005,$05000500,$05000505,$05050000,$05050005,$05050500,$05050505
    dc.l    $00000000,$00000006,$00000600,$00000606,$00060000,$00060006,$00060600,$00060606
    dc.l    $06000000,$06000006,$06000600,$06000606,$06060000,$06060006,$06060600,$06060606
    dc.l    $00000000,$00000009,$00000900,$00000909,$00090000,$00090009,$00090900,$00090909
    dc.l    $09000000,$09000009,$09000900,$09000909,$09090000,$09090009,$09090900,$09090909
    dc.l    $00000000,$0000000A,$00000A00,$00000A0A,$000A0000,$000A000A,$000A0A00,$000A0A0A
    dc.l    $0A000000,$0A00000A,$0A000A00,$0A000A0A,$0A0A0000,$0A0A000A,$0A0A0A00,$0A0A0A0A
    dc.l    $00000000,$0000000D,$00000D00,$00000D0D,$000D0000,$000D000D,$000D0D00,$000D0D0D
    dc.l    $0D000000,$0D00000D,$0D000D00,$0D000D0D,$0D0D0000,$0D0D000D,$0D0D0D00,$0D0D0D0D
    dc.l    $00000000,$0000000E,$00000E00,$00000E0E,$000E0000,$000E000E,$000E0E00,$000E0E0E
    dc.l    $0E000000,$0E00000E,$0E000E00,$0E000E0E,$0E0E0000,$0E0E000E,$0E0E0E00,$0E0E0E0E
;; Quartet (OU des deux plans) -> masque de 4 pixels ($FF si non nul)
gpu_smask:
    dc.l    $00000000,$000000FF,$0000FF00,$0000FFFF,$00FF0000,$00FF00FF,$00FFFF00,$00FFFFFF
    dc.l    $FF000000,$FF0000FF,$FF00FF00,$FF00FFFF,$FFFF0000,$FFFF00FF,$FFFFFF00,$FFFFFFFF
;; Quartet aux bits inversés
gpu_revnib:
    dc.l    $0,$8,$4,$C,$2,$A,$6,$E,$1,$9,$5,$D,$3,$B,$7,$F
;; Variables du rendu du décor
gb_vars:    dcb.l   11,0               ; (r14+GB_x)
gb_rs:      dc.l    0                  ; (rangée & 2) << 1 : décalage des attributs
;; Partagé avec le 68000 (accès en move.l seulement) : 1 = rendu demandé /
;; en cours, remis à 0 par le GPU (lu en RAM locale par gpu_wait)
gpu_busy:   dc.l    0
    .if ^^defined PERFHUD
gpu_end_vc: dc.l    0                  ; VC à la fin du dernier rendu (HUD perfhud)
    .endif
gpu_end:
