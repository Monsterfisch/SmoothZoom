-- Assembly for Smooth Zoom. Every name in capitals is a value the module passes in
-- (core.allocateAssembly writes them as constants in front of the script). Labels are plain
-- global names with a per-script prefix, so no script depends on fasm's local-label rules.

local T = {}

-- Replaces `call renderMap`. Runs before the map is drawn: takes the time, lets lua step the
-- zoom when the wheel moved, an animation runs or the Z key switched the game's zoom, latches
-- "zoomed this frame" and works out where the mouse is on the map picture. Zoomed out past the
-- game's zoomed-out view, the top of the map surface is cleared to black first: rows the game
-- leaves out there (see T.rows) would otherwise keep old pictures. Then it goes on into
-- renderMap, which returns to the game's call site.
T.pre = [[
  pushad
  ; timing: the time between frames, and the frame's start
  rdtsc
  mov ecx, eax
  sub ecx, [D_PT0]
  cmp dword [D_PT0], 0
  je pre_first
  add [D_PFI], ecx
  adc dword [D_PFI+4], 0
pre_first:
  mov [D_PT0], eax
  mov dword [D_PVALID], 1
  call dword [TIMEGET]
  mov [D_NOW], eax
  mov dword [D_MAPFRAME], 1
  mov eax, [VPZOOM]
  cmp eax, [D_LASTFLAG]
  jne pre_step
  cmp dword [D_PFRAMES], PROF_FRAMES
  jae pre_step
  mov eax, [D_WHEEL]
  or eax, [D_NEEDSTEP]
  jz pre_nostep
pre_step:
  call PAD
pre_nostep:
  xor eax, eax
  cmp dword [D_RFIX], 0x10000
  setne al
  mov [D_ACTIVE], eax
  mov eax, [MOUSEX]
  imul dword [D_RFIX]
  shrd eax, edx, 16
  mov [D_SMX], eax
  mov eax, [MOUSEY]
  imul dword [D_RFIX]
  shrd eax, edx, 16
  mov [D_SMY], eax
  ; zoomed out past the view the game draws, it may redraw the map only every EVERY frames:
  ; in between, the last finished picture is put back (T.ucall) and the game's map is skipped
  mov dword [D_SKIP], 0
  cmp dword [D_RFIX], 0x10000
  jbe pre_full
  cmp dword [D_EVERY], 1
  jbe pre_full
  cmp dword [D_SAVED], 0
  je pre_full
  mov eax, [D_RFIX]
  cmp eax, [D_SRFIX]
  jne pre_full
  mov eax, [RESX]
  cmp eax, [D_SRESX]
  jne pre_full
  mov eax, [RESY]
  cmp eax, [D_SRESY]
  jne pre_full
  mov eax, [HUDFLAG]
  cmp eax, [D_SHUD]
  jne pre_full
  mov eax, [D_COUNT]
  inc eax
  cmp eax, [D_EVERY]
  jae pre_full
  mov [D_COUNT], eax
  mov dword [D_SKIP], 1
  rdtsc
  mov [D_PT1], eax
  popad
  ret
pre_full:
  mov dword [D_COUNT], 0
  cmp dword [D_RFIX], 0x10000
  jbe pre_noclear
  mov ecx, [D_CLEARDW]
  mov edi, [SURFPTR]
  test edi, edi
  jz pre_noclear
  test ecx, ecx
  jz pre_noclear
  xor eax, eax
  cld
  rep stosd
pre_noclear:
  rdtsc
  mov [D_PT1], eax
  popad
  jmp RENDERMAP
]]

-- Replaces `call renderDisplayElements` right after the map. The display elements are held
-- back to T.ucall, after what other modules draw on the map and after the enlargement, so these
-- screen texts stay sharp and on top at every zoom. The map layers (Map Render) run here, on
-- the picture before it is enlarged.
T.rde = [[
  push eax
  push edx
  rdtsc
  mov [D_PT2], eax
  or dword [D_PVALID], 2
  pop edx
  pop eax
  cmp dword [D_SKIP], 0
  jne rde_skip
  jmp LAYERS
rde_skip:
  ret
]]

-- Replaces `call updateBuildingPreviewPosition`, which comes after everything other modules
-- draw on the map in the frame hooks before it. While zoomed, resample the picture to the
-- screen; then Map Render's screen layers, then the display elements that were held back. Then
-- the game's call goes on as before.
T.ucall = [[
  pushad
  rdtsc
  mov [D_PT3], eax
  cmp dword [D_SKIP], 0
  jne uc_restore
  cmp dword [D_ACTIVE], 0
  je uc_draw
  mov dword [D_UBASE], 0
  call UPSCALE
  ; keep the finished picture for the frames that skip the map
  mov dword [D_SAVED], 0
  cmp dword [D_EVERY], 1
  jbe uc_draw
  cmp dword [D_RFIX], 0x10000
  jbe uc_draw
  mov esi, [D_UBASE]
  test esi, esi
  jz uc_draw
  mov edi, SAVEBUF
  mov edx, [D_UH]
uc_save:
  push esi
  mov ecx, [D_UW]
  shr ecx, 1
  cld
  rep movsd
  pop esi
  add esi, PITCH
  dec edx
  jnz uc_save
  mov eax, [D_RFIX]
  mov [D_SRFIX], eax
  mov eax, [RESX]
  mov [D_SRESX], eax
  mov eax, [RESY]
  mov [D_SRESY], eax
  mov eax, [HUDFLAG]
  mov [D_SHUD], eax
  mov dword [D_SAVED], 1
  jmp uc_draw
uc_restore:
  mov edi, [SURFPTR]
  test edi, edi
  jz uc_draw
  mov eax, [CAMY]
  imul eax, eax, PITCH
  add edi, eax
  mov eax, [CAMX]
  lea edi, [edi+eax*2]
  mov esi, SAVEBUF
  mov edx, [D_UH]
uc_put:
  push edi
  mov ecx, [D_UW]
  shr ecx, 1
  cld
  rep movsd
  pop edi
  add edi, PITCH
  dec edx
  jnz uc_put
uc_draw:
  rdtsc
  mov [D_PT4], eax
  call SCREEN
  rdtsc
  mov [D_PT5], eax
  call RDE
  rdtsc
  mov [D_PT6], eax
  ; a whole frame was timed: add each part (cycles, 64-bit sums)
  cmp dword [D_PVALID], 3
  jne uc_untimed
  xor ecx, ecx
uc_sum:
  mov eax, [D_PT1+ecx*4]
  sub eax, [D_PT0+ecx*4]
  add [D_PSUM+ecx*8], eax
  adc dword [D_PSUM+4+ecx*8], 0
  inc ecx
  cmp ecx, 6
  jb uc_sum
  inc dword [D_PFRAMES]
uc_untimed:
  mov dword [D_PVALID], 0
  popad
  jmp UBPPFN
]]

-- Enlarges the top-left (width / zoom) x (height / zoom) of the visible map picture to the
-- whole map area, in place on the map surface. Every result pixel samples the source at its
-- own centre ((x + 0.5) / zoom - 0.5, sz_pos). Enlarging in "sharp" mode the weight between
-- two source pixels is steepened by the zoom (sharp bilinear): a source pixel stays one solid
-- block and only the one-pixel seam to its neighbour is blended. Rows go bottom-up: every source row a result
-- row needs lies at or above it, so nothing is read after it was overwritten (the line
-- buffers keep the two source rows in use). Smooth: bilinear in 5-bit steps per colour field,
-- first along each source row into a line buffer, then between the two lines; SSE2, eight
-- pixels at a time (the last eight of a row overlap the ones before). The 1555 alpha bit is
-- taken from the upper-left sample. Sharp: the nearest pixel, right to left in each row.
-- UK holds 16-byte aligned constants: +0 words 0x1F, +16 words green mask, +32 red shift,
-- +48 dwords 16, +64 dwords alpha (1 or 0), +80 words 16, +96 words alpha mask.
T.upscale = [[
  mov ebp, [RESX]
  mov ebx, [RESY]
  cmp dword [HUDFLAG], 2
  je us_full
  sub ebx, 0x80
us_full:
  cmp ebp, 8
  jl us_done
  cmp ebp, 4056
  jg us_done
  cmp ebx, 1
  jl us_done
  cmp ebx, 2040
  jg us_done
  cmp dword [D_RFIX], 0x10000
  je us_done
  cmp dword [D_RFIX], 0x40000
  ja us_done
  mov [D_UW], ebp
  mov [D_UH], ebx
  mov edi, [SURFPTR]
  test edi, edi
  jz us_done
  mov eax, [CAMY]
  imul eax, eax, PITCH
  add edi, eax
  mov eax, [CAMX]
  lea edi, [edi+eax*2]
  mov [D_UBASE], edi
  mov eax, 0x003F003F
  mov ecx, 11
  xor edx, edx
  xor esi, esi
  cmp dword [COLORMODE], 0x565
  je us_k
  mov eax, 0x001F001F
  mov ecx, 10
  mov edx, 1
  mov esi, 0x80008000
us_k:
  movd xmm0, eax
  pshufd xmm0, xmm0, 0
  movdqa [UK+16], xmm0
  movd xmm0, ecx
  movdqa [UK+32], xmm0
  movd xmm0, edx
  pshufd xmm0, xmm0, 0
  movdqa [UK+64], xmm0
  movd xmm0, esi
  pshufd xmm0, xmm0, 0
  movdqa [UK+96], xmm0
  mov eax, 0x001F001F
  movd xmm0, eax
  pshufd xmm0, xmm0, 0
  movdqa [UK], xmm0
  mov eax, 16
  movd xmm0, eax
  pshufd xmm0, xmm0, 0
  movdqa [UK+48], xmm0
  mov eax, 0x00100010
  movd xmm0, eax
  pshufd xmm0, xmm0, 0
  movdqa [UK+80], xmm0
  xor edi, edi
us_colloop:
  mov eax, edi
  call sz_pos
  add ecx, ecx
  mov [COLOFF+edi*4], ecx
  mov esi, eax
  shl esi, 16
  neg eax
  add eax, 32
  or eax, esi
  mov [COLW+edi*4], eax
  inc edi
  cmp edi, ebp
  jb us_colloop
  cmp dword [D_RFIX], 0x10000
  ja ds_start
  cmp dword [D_SMOOTH], 0
  je us_near
  mov dword [D_UCACHED], 0xFFFFFFFE
  mov dword [D_ULA], LINE0
  mov dword [D_ULB], LINE1
  mov eax, [D_UH]
  dec eax
  mov [D_UDY], eax
us_row:
  mov eax, [D_UDY]
  call sz_pos
  mov [D_UWY], eax
  mov edx, 32
  sub edx, eax
  mov [D_UWYC], edx
  cmp ecx, [D_UCACHED]
  je us_have
  mov eax, [D_UCACHED]
  dec eax
  cmp ecx, eax
  jne us_both
  mov eax, [D_ULA]
  mov edx, [D_ULB]
  mov [D_ULB], eax
  mov [D_ULA], edx
  mov [D_UCACHED], ecx
  mov eax, ecx
  mov edx, [D_ULA]
  call us_hpass
  jmp us_have
us_both:
  mov [D_UCACHED], ecx
  mov eax, ecx
  mov edx, [D_ULA]
  call us_hpass
  mov eax, [D_UCACHED]
  inc eax
  mov edx, [D_ULB]
  call us_hpass
us_have:
  call us_vpass
  dec dword [D_UDY]
  jns us_row
us_done:
  ret

; eax = result column or row -> ecx = source column or row, eax = weight of the next one
; (0..31). Position i * RFIX + D_ACC0 in 16.16 (D_ACC0: half a source step, minus half a pixel
; when blending), never before 0. D_SHARP: weight (frac - 0.5) * zoom + 0.5, kept in 0..1.
; Clobbers edx.
sz_pos:
  mul dword [D_RFIX]
  add eax, [D_ACC0]
  jns sz_p1
  xor eax, eax
sz_p1:
  mov ecx, eax
  shr ecx, 16
  and eax, 0xFFFF
  cmp dword [D_SHARP], 0
  je sz_p3
  sub eax, 0x8000
  imul dword [D_MFIX]
  shrd eax, edx, 16
  add eax, 0x8000
  jns sz_p2
  xor eax, eax
sz_p2:
  cmp eax, 0xFFFF
  jbe sz_p3
  mov eax, 0xFFFF
sz_p3:
  shr eax, 11
  ret

; eax = source row, edx = line buffer: per colour field (a * (32 - w) + b * w + 16) >> 5 of the
; two source pixels of each column, as 16-bit pixels.
us_hpass:
  push ebx
  push esi
  push edi
  push ebp
  mov esi, eax
  imul esi, esi, PITCH
  add esi, [D_UBASE]
  mov edi, edx
  mov ebp, [D_UW]
  sub ebp, 8
  xor ecx, ecx
us_hloop:
  cmp ecx, ebp
  jbe us_hgo
  mov ecx, ebp
us_hgo:
  mov ebx, [COLOFF+ecx*4]
  movd xmm0, [esi+ebx]
  mov ebx, [COLOFF+ecx*4+4]
  movd xmm1, [esi+ebx]
  punpckldq xmm0, xmm1
  mov ebx, [COLOFF+ecx*4+8]
  movd xmm1, [esi+ebx]
  mov ebx, [COLOFF+ecx*4+12]
  movd xmm2, [esi+ebx]
  punpckldq xmm1, xmm2
  punpcklqdq xmm0, xmm1
  mov ebx, [COLOFF+ecx*4+16]
  movd xmm1, [esi+ebx]
  mov ebx, [COLOFF+ecx*4+20]
  movd xmm2, [esi+ebx]
  punpckldq xmm1, xmm2
  mov ebx, [COLOFF+ecx*4+24]
  movd xmm2, [esi+ebx]
  mov ebx, [COLOFF+ecx*4+28]
  movd xmm3, [esi+ebx]
  punpckldq xmm2, xmm3
  punpcklqdq xmm1, xmm2
  movdqu xmm2, [COLW+ecx*4]
  movdqu xmm3, [COLW+ecx*4+16]
  movdqa xmm4, xmm0
  pand xmm4, [UK]
  pmaddwd xmm4, xmm2
  movdqa xmm5, xmm1
  pand xmm5, [UK]
  pmaddwd xmm5, xmm3
  paddd xmm4, [UK+48]
  paddd xmm5, [UK+48]
  psrld xmm4, 5
  psrld xmm5, 5
  packssdw xmm4, xmm5
  movdqa xmm7, xmm4
  movdqa xmm4, xmm0
  psrlw xmm4, 5
  pand xmm4, [UK+16]
  pmaddwd xmm4, xmm2
  movdqa xmm5, xmm1
  psrlw xmm5, 5
  pand xmm5, [UK+16]
  pmaddwd xmm5, xmm3
  paddd xmm4, [UK+48]
  paddd xmm5, [UK+48]
  psrld xmm4, 5
  psrld xmm5, 5
  packssdw xmm4, xmm5
  psllw xmm4, 5
  por xmm7, xmm4
  movdqa xmm4, xmm0
  psrlw xmm4, [UK+32]
  pand xmm4, [UK]
  pmaddwd xmm4, xmm2
  movdqa xmm5, xmm1
  psrlw xmm5, [UK+32]
  pand xmm5, [UK]
  pmaddwd xmm5, xmm3
  paddd xmm4, [UK+48]
  paddd xmm5, [UK+48]
  psrld xmm4, 5
  psrld xmm5, 5
  packssdw xmm4, xmm5
  psllw xmm4, [UK+32]
  por xmm7, xmm4
  psrld xmm0, 15
  pand xmm0, [UK+64]
  psrld xmm1, 15
  pand xmm1, [UK+64]
  packssdw xmm0, xmm1
  psllw xmm0, 15
  por xmm7, xmm0
  movdqu [edi+ecx*2], xmm7
  add ecx, 8
  cmp ecx, [D_UW]
  jb us_hloop
  pop ebp
  pop edi
  pop esi
  pop ebx
  ret

; result row D_UDY: per colour field (a * (32 - wy) + b * wy + 16) >> 5 of the two lines
us_vpass:
  mov edi, [D_UDY]
  imul edi, edi, PITCH
  add edi, [D_UBASE]
  mov esi, [D_ULA]
  mov ebx, [D_ULB]
  movd xmm6, [D_UWY]
  pshuflw xmm6, xmm6, 0
  punpcklqdq xmm6, xmm6
  movd xmm5, [D_UWYC]
  pshuflw xmm5, xmm5, 0
  punpcklqdq xmm5, xmm5
  mov edx, [D_UW]
  sub edx, 8
  xor ecx, ecx
us_vloop:
  cmp ecx, edx
  jbe us_vgo
  mov ecx, edx
us_vgo:
  movdqu xmm0, [esi+ecx*2]
  movdqu xmm1, [ebx+ecx*2]
  movdqa xmm2, xmm0
  pand xmm2, [UK]
  pmullw xmm2, xmm5
  movdqa xmm3, xmm1
  pand xmm3, [UK]
  pmullw xmm3, xmm6
  paddw xmm2, xmm3
  paddw xmm2, [UK+80]
  psrlw xmm2, 5
  movdqa xmm7, xmm2
  movdqa xmm2, xmm0
  psrlw xmm2, 5
  pand xmm2, [UK+16]
  pmullw xmm2, xmm5
  movdqa xmm3, xmm1
  psrlw xmm3, 5
  pand xmm3, [UK+16]
  pmullw xmm3, xmm6
  paddw xmm2, xmm3
  paddw xmm2, [UK+80]
  psrlw xmm2, 5
  psllw xmm2, 5
  por xmm7, xmm2
  movdqa xmm2, xmm0
  psrlw xmm2, [UK+32]
  pand xmm2, [UK]
  pmullw xmm2, xmm5
  movdqa xmm3, xmm1
  psrlw xmm3, [UK+32]
  pand xmm3, [UK]
  pmullw xmm3, xmm6
  paddw xmm2, xmm3
  paddw xmm2, [UK+80]
  psrlw xmm2, 5
  psllw xmm2, [UK+32]
  por xmm7, xmm2
  pand xmm0, [UK+96]
  por xmm7, xmm0
  movdqu [edi+ecx*2], xmm7
  add ecx, 8
  cmp ecx, [D_UW]
  jb us_vloop
  ret

us_near:
  mov eax, [D_UH]
  dec eax
  mov [D_UDY], eax
us_nrow:
  mov eax, [D_UDY]
  call sz_pos
  imul esi, ecx, PITCH
  add esi, [D_UBASE]
  mov edi, [D_UDY]
  imul edi, edi, PITCH
  add edi, [D_UBASE]
  mov ecx, [D_UW]
us_nloop:
  dec ecx
  mov ebx, [COLOFF+ecx*4]
  mov ax, [esi+ebx]
  mov [edi+ecx*2], ax
  test ecx, ecx
  jnz us_nloop
  dec dword [D_UDY]
  jns us_nrow
  ret

; ---- shrinking (zoom below the game's zoomed-out view): rows top-down, each source row a
; result row needs lies at or below it, so it is read before anything overwrites it.
ds_start:
  cmp dword [D_SMOOTH], 0
  je ds_near
  mov dword [D_UCACHED], 0xFFFFFFFE
  mov dword [D_ULA], LINE0
  mov dword [D_ULB], LINE1
  mov dword [D_UDY], 0
ds_row:
  mov eax, [D_UDY]
  call sz_pos
  mov [D_UWY], eax
  mov edx, 32
  sub edx, eax
  mov [D_UWYC], edx
  cmp ecx, [D_UCACHED]
  je ds_have
  mov eax, [D_UCACHED]
  inc eax
  cmp ecx, eax
  jne ds_both
  mov eax, [D_ULA]
  mov edx, [D_ULB]
  mov [D_ULB], eax
  mov [D_ULA], edx
  mov [D_UCACHED], ecx
  lea eax, [ecx+1]
  mov edx, [D_ULB]
  call us_hpass
  jmp ds_have
ds_both:
  mov [D_UCACHED], ecx
  mov eax, ecx
  mov edx, [D_ULA]
  call us_hpass
  mov eax, [D_UCACHED]
  inc eax
  mov edx, [D_ULB]
  call us_hpass
ds_have:
  call us_vpass
  mov eax, [D_UDY]
  inc eax
  mov [D_UDY], eax
  cmp eax, [D_UH]
  jb ds_row
  ret

ds_near:
  mov dword [D_UDY], 0
ds_nrow:
  mov eax, [D_UDY]
  call sz_pos
  imul esi, ecx, PITCH
  add esi, [D_UBASE]
  mov edi, [D_UDY]
  imul edi, edi, PITCH
  add edi, [D_UBASE]
  xor ecx, ecx
ds_nloop:
  mov ebx, [COLOFF+ecx*4]
  mov ax, [esi+ebx]
  mov [edi+ecx*2], ax
  inc ecx
  cmp ecx, [D_UW]
  jb ds_nloop
  mov eax, [D_UDY]
  inc eax
  mov [D_UDY], eax
  cmp eax, [D_UH]
  jb ds_nrow
  ret
]]

-- Wraps setupViewport(x, y, width, height), the per-resolution table of how many tiles and
-- rows the map draws, where its middle is and how fast it scrolls. Before the game's code runs
-- the fields get back the game's own last values (D_BASE), so the game sees exactly what it
-- would without the zoom, also in fields a branch does not write; afterwards D_BASE takes the
-- game's new values. Then, while zoomed, the fields are made smaller for the zoom: fewer tiles,
-- the middle moved, scrolling slower by the zoom. At 100 % the game's own values stay. Then
-- the camera is clamped again for the new size. The next frame steps the zoom, so a new screen
-- size is checked before the map is drawn at it.
T.setup = [[
  mov dword [D_NEEDSTEP], 1
  push ecx
  mov eax, [D_BASE+0]
  mov [ecx+0x88], eax
  mov eax, [D_BASE+4]
  mov [ecx+0x8C], eax
  mov eax, [D_BASE+8]
  mov [ecx+0xAC], eax
  mov eax, [D_BASE+12]
  mov [ecx+0xB0], eax
  mov eax, [D_BASE+16]
  mov [ecx+0xA4], eax
  mov eax, [D_BASE+20]
  mov [ecx+0xA8], eax
  mov eax, [D_BASE+24]
  mov [SC2C], eax
  mov eax, [D_BASE+28]
  mov [SC30], eax
  mov eax, [D_BASE+32]
  mov [SC34], eax
  push dword [esp+0x14]
  push dword [esp+0x14]
  push dword [esp+0x14]
  push dword [esp+0x14]
  call sw_tramp
  pop ecx
  push ebx
  push esi
  push edi
  push ebp
  mov eax, [ecx+0x88]
  mov [D_BASE+0], eax
  mov eax, [ecx+0x8C]
  mov [D_BASE+4], eax
  mov eax, [ecx+0xAC]
  mov [D_BASE+8], eax
  mov eax, [ecx+0xB0]
  mov [D_BASE+12], eax
  mov eax, [ecx+0xA4]
  mov [D_BASE+16], eax
  mov eax, [ecx+0xA8]
  mov [D_BASE+20], eax
  mov eax, [SC2C]
  mov [D_BASE+24], eax
  mov eax, [SC30]
  mov [D_BASE+28], eax
  mov eax, [SC34]
  mov [D_BASE+32], eax
  mov dword [D_CLIPADD], 0
  cmp dword [D_RFIX], 0x10000
  je sw_out
  mov esi, 1
  cmp dword [ecx+0x90], 0
  je sw_f1
  mov esi, 2
sw_f1:
  mov eax, [esp+0x1C]
  mov ebp, eax
  mul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, 2
  sub ebp, eax
  mov eax, [esp+0x20]
  mov edi, eax
  mul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, 2
  sub edi, eax
  mov eax, ebp
  sar eax, 5
  imul eax, esi
  mov edx, [D_BASE]
  sub edx, eax
  cmp edx, 4
  jge sw_88a
  mov edx, 4
sw_88a:
  cmp edx, 220
  jle sw_88
  mov edx, 220
sw_88:
  mov [ecx+0x88], edx
  mov eax, edi
  sar eax, 3
  imul eax, esi
  mov edx, [D_BASE+4]
  sub edx, eax
  cmp edx, 4
  jge sw_8c
  mov edx, 4
sw_8c:
  cmp edx, 400
  jle sw_8c2
  mov edx, 400
sw_8c2:
  mov [ecx+0x8C], edx
  lea eax, [ebp+32]
  sar eax, 6
  imul eax, esi
  mov edx, [D_BASE+8]
  sub edx, eax
  mov [ecx+0xAC], edx
  lea eax, [edi+8]
  sar eax, 4
  imul eax, esi
  mov edx, [D_BASE+12]
  sub edx, eax
  mov [ecx+0xB0], edx
  lea eax, [ebp+edi*2+32]
  sar eax, 6
  imul eax, esi
  mov edx, [D_BASE+16]
  sub edx, eax
  mov [ecx+0xA4], edx
  mov eax, ebp
  sub eax, edi
  sub eax, edi
  add eax, 32
  sar eax, 6
  imul eax, esi
  add eax, [D_BASE+20]
  mov [ecx+0xA8], eax
  test edi, edi
  jns sw_noclip
  mov eax, edi
  neg eax
  imul eax, esi
  add eax, 32
  mov [D_CLIPADD], eax
sw_noclip:
  mov eax, [D_BASE+24]
  imul eax, [D_RFIX]
  add eax, 0x8000
  sar eax, 16
  cmp eax, 1
  jge sw_s0
  mov eax, 1
sw_s0:
  mov [SC2C], eax
  mov eax, [D_BASE+28]
  imul eax, [D_MFIX]
  add eax, 0x8000
  sar eax, 16
  cmp eax, 1
  jge sw_s1
  mov eax, 1
sw_s1:
  mov [SC30], eax
  mov eax, [D_BASE+32]
  imul eax, [D_RFIX]
  add eax, 0x8000
  sar eax, 16
  cmp eax, 1
  jge sw_s2
  mov eax, 1
sw_s2:
  mov [SC34], eax
  push ecx
  call MAPSIZE
  pop ecx
sw_out:
  pop ebp
  pop edi
  pop esi
  pop ebx
  ret 0x10
sw_tramp:
  mov eax, [esp+4]
  mov edx, [esp+0xC]
  jmp SETUPFN+8
]]

-- In updateBuildingPreviewPosition(x, y), after its own "is the mouse on the map / on a menu
-- part" tests (which stay in screen pixels): turn x and y into map-picture pixels for
-- everything after, which is all about tiles. ebp holds y there too.
T.ubpp = [[
  push eax
  push edx
  mov eax, [esp+0x44]
  sub eax, [esi+RECTL]
  imul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, [esi+RECTL]
  mov [esp+0x44], eax
  mov eax, [esp+0x48]
  sub eax, [esi+RECTT]
  imul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, [esi+RECTT]
  mov [esp+0x48], eax
  mov ebp, eax
  pop edx
  pop eax
  xor ecx, ecx
  cmp [esi], ecx
  jne UB_TARGET
  jmp UB_BACK
]]

-- esi = a box of four dwords (left, top, right, bottom) in the game's own map coordinates
-- for 100 %, edi = where the same box goes for the magnified picture.
T.calcbox = [[
  push eax
  push ebx
  push ecx
  push edx
  mov ebx, [CAMX]
  mov ecx, [CAMY]
  cmp dword [VPZOOM], 0
  je cb_in
  add ebx, ebx
  add ecx, ecx
cb_in:
  mov eax, [esi]
  sub eax, ebx
  imul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, ebx
  mov [edi], eax
  mov eax, [esi+4]
  sub eax, ecx
  imul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, ecx
  mov [edi+4], eax
  mov eax, [esi+8]
  sub eax, ebx
  imul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, ebx
  mov [edi+8], eax
  mov eax, [esi+12]
  sub eax, ecx
  imul dword [D_RFIX]
  shrd eax, edx, 16
  add eax, ecx
  mov [edi+12], eax
  pop edx
  pop ecx
  pop ebx
  pop eax
  ret
]]

-- Entry of a function that reads the drag box or the click box: fill the magnified copy,
-- run the instructions the jump replaced (RELOC, filled in by the module), go on.
T.boxEntry = [[
  push esi
  push edi
  mov esi, BOXSRC
  mov edi, BOXDST
  call CALCBOX
  pop edi
  pop esi
RELOC
  jmp BOXBACK
]]

-- Replaces `call moveOverlappingMenuPartsToMapSurface`, the last thing drawn on the map before
-- the frame is shown: the zoom label, a dark box with "150%", right above the minimap's right
-- corner (bottom right of the screen without the menu).
T.label = [[
  call MOMPFN
  mov eax, [D_MAPFRAME]
  test eax, eax
  je lb_ret
  mov dword [D_MAPFRAME], 0
  cmp dword [D_LABELON], 0
  je lb_ret
  cmp dword [MODAL], 0
  jne lb_ret
  pushad
  mov ebp, [RESX]
  mov ebx, [RESY]
  cmp dword [HUDFLAG], 2
  je lb_full
  sub ebx, 0x80
lb_full:
  lea eax, [ebp-8]
  lea edx, [ebx-6]
  cmp dword [HUDFLAG], 2
  je lb_pos
  mov ecx, [MMSTATE+0x28]
  add ecx, [MMSTATE+0x20]
  mov esi, [MMSTATE+0x2C]
  cmp ecx, 64
  jl lb_pos
  cmp ecx, ebp
  jg lb_pos
  cmp esi, 32
  jl lb_pos
  mov eax, ecx
  lea edx, [esi-2]
lb_pos:
  lea ecx, [ebx-2]
  cmp edx, ecx
  jle lb_b
  mov edx, ecx
lb_b:
  add eax, [CAMX]
  add edx, [CAMY]
  mov [D_LR], eax
  mov [D_LB], edx
  sub eax, [D_LABELW]
  mov [D_LL], eax
  sub edx, 20
  mov [D_LT], edx
  mov dword [PENTARGET], 1
  push 10
  push dword [D_LB]
  push dword [D_LR]
  push dword [D_LT]
  push dword [D_LL]
  mov ecx, PENCIL
  call BOXFN
  mov dword [PENTARGET], 0
  mov dword [TEXTTARGET], 1
  push 0
  push 0
  push 0x12
  push 0
  push 0xFFFFFF
  push 0
  mov eax, [D_LT]
  add eax, 4
  push eax
  mov eax, [D_LL]
  add eax, 6
  push eax
  push D_LABELSTR
  mov ecx, TEXTMGR
  call TEXTFN
  mov dword [TEXTTARGET], 0
  popad
lb_ret:
  ret
]]


-- Replaces renderMap's `call setMapSurfaceHeightRange(top, bottom)`: while the map is drawn
-- taller than the screen (zoomed out past the zoomed-out view), the bottom goes down with it.
T.clip = [[
  push eax
  mov eax, [D_CLIPADD]
  add [esp+0xC], eax
  pop eax
  jmp CLIPFN
]]

-- In renderMap where the first table index is stored (`mov ecx, ebx / mov [esp+0x40], edx`):
-- zoomed out past the zoomed-out view, stop the rows where the screen-to-tile table of this
-- map turn (80400 entries) runs out. A row reads up to tiles-per-row entries past its first
-- index, and rows move 200 and 201 entries on in turn, so k rows after the first fit while
-- k * 401 <= 2 * (last entry - first index - tiles-per-row) - 1. Reading past the table is what
-- crashes the game when it draws too many rows.
T.rows = [[
  mov ecx, ebx
  mov [esp+0x40], edx
  cmp dword [D_RFIX], 0x10000
  jbe rw_back
  push eax
  push ecx
  push edx
  mov eax, [ORIENT]
  mov ecx, 8
  cmp eax, 6
  jne rw_n6
  mov ecx, 0x13A18
  jmp rw_got
rw_n6:
  cmp eax, 4
  jne rw_n4
  mov ecx, 0x27428
  jmp rw_got
rw_n4:
  cmp eax, 2
  jne rw_got
  mov ecx, 0x3AE38
rw_got:
  add ecx, 80400 - 1
  sub ecx, edx
  sub ecx, [ebx+0x88]
  mov eax, [esp+0x64]
  test ecx, ecx
  jl rw_pos
  inc eax
  lea ecx, [ecx+ecx-1]
  test ecx, ecx
  jle rw_pos
  push eax
  mov eax, ecx
  xor edx, edx
  mov ecx, 401
  div ecx
  pop ecx
  add eax, ecx
rw_pos:
  cmp [esp+0x68], eax
  jle rw_done
  mov [esp+0x68], eax
rw_done:
  pop edx
  pop ecx
  pop eax
rw_back:
  jmp ROWSBACK
]]

-- In playSFXAtLocation (every sound the game plays at a map spot: workers, fights, buildings)
-- where the volume is stored (`lea ecx, [ecx+ecx*2+0x3EA] / mov [esi+ecx*8], eax`): zoomed
-- out, the volume is multiplied by D_SOUND / 256. A sound that had any volume keeps at least 1,
-- so it gets quieter but is never muted.
T.sound = [[
  test eax, eax
  jle sd_store
  imul eax, [D_SOUND]
  shr eax, 8
  jnz sd_store
  inc eax
sd_store:
  lea ecx, [ecx+ecx*2+0x3EA]
  mov [esi+ecx*8], eax
  jmp SOUNDBACK
]]

-- At the start of playSoundStreamUnk(stream, file, ...): ambient stream 1 starting the fire loop
-- (the game's own pointer to its file name, from the ambient table) sets D_FIRE, anything
-- else on stream 1 clears it.
T.fireStart = [[
  cmp dword [esp+4], 1
  jne fs_orig
  xor eax, eax
  mov edx, [esp+8]
  cmp edx, [FIREWAV]
  sete al
  mov [D_FIRE], eax
fs_orig:
  push esi
  mov esi, ecx
  cmp dword [esi+8], 0
  jmp FSBACK
]]

-- Replaces the game's three calls of AIL_set_stream_volume(stream, volume) (start, volume
-- change, sound volume option): while stream 1 plays the fire loop, its volume is multiplied by
-- D_SOUND / 256 like the map sounds, never below 1.
T.fireVolume = [[
  mov eax, [esp+4]
  cmp eax, [STREAM1]
  jne fv_go
  cmp dword [D_FIRE], 0
  je fv_go
  mov eax, [esp+8]
  test eax, eax
  jle fv_go
  imul eax, [D_SOUND]
  shr eax, 8
  jnz fv_set
  inc eax
fv_set:
  mov [esp+8], eax
fv_go:
  jmp dword [AILVOL]
]]

return T
