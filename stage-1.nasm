; -*- mode: nasm -*-
; Bootloader Stage 1

%include "common.mac"


%assign BOOT_SIGNATURE			0xAA55
%assign BOOT_SIGNATURE_OFFSET	0x1FE

%assign MAX_SECTORS_PER_READ	128

%assign STAGE1_EXPORTS_OFFSET	0x1C0

struc Frame
	.cur_sector			resw 1
	.cur_cylinder		resw 1
	.rem_sectors		resw 1
	.cur_dest_addr		resw 1
	.n_heads			resw 1
	.n_cylinders		resw 1
	.sectors_per_track	resw 1
	.drive				resb 1
	.cur_head			resb 1
endstruc

%macro ERROR 1
	mov si, %1
	jmp die
%endmacro


	org STAGE1_ADDR

	cpu 8086


;-------------------------------------------------------------------------------
; _Noreturn void start (void)
;-------------------------------------------------------------------------------
;	The first-stage loader entrypoint. The BIOS jumps here after POST.
;
; Inputs
;	DL	drive	The drive number where this sector was read from. This parameter
;				is supplied by the BIOS.
;-------------------------------------------------------------------------------
start:
	; Set up segment registers and stack.
	xor ax, ax
	mov ds, ax	; DS = 0x0000
	cli	; IF be disabled while SS:SP is not a valid stack because an interrupt
		; would write to the stack.
	mov ss, ax	; SS = 0x0000
	mov sp, STAGE1_ADDR	; The stack grows downward from the start of our code.
	sti

.check_cpu_model:
	; Next, check the CPU model. We would like to use some instructions not
	; available on the 8086/8088 (e.g., shift by immediate other than 1), and
	; the kernel requires an 80386 or newer for 32-bit protected mode.

	; First, determine if we are on an 8086/8088 or 80186/80188. Even though we
	; ultimately require an 80386 or newer, the method for differentiating the
	; 80386 from the 80286 does not work for earlier processors.
	; 
	; The 8086/8088 and 80186/80188 can be distinguished from later processors
	; by observing the behavior of the PUSH SP instruction: the 8086/8088 and
	; 80186/188 decrement SP before writing it to the stack, whereas the 80286
	; and later processors write the value of SP before it is decremented.
	push sp
	pop bp
	cmp bp, sp
	je .continue_80286_or_newer

.on_unsupported_cpu:
	ERROR errmsg_unsupported_cpu

	cpu 286

.continue_80286_or_newer:
	; Next, distinguish between 80286 and 80386 and newer. Here, I am inspired
	; by Robert R. Collins' method
	; (<https://www.rcollins.org/ddj/Nov96/Nov96.html>) because it relies only
	; on documented behavior. In particular, I install .on_unsupported_cpu as
	; the #UD ISR and then execute an instruction introduced in the 80386. 

	; Swap the current #UD ISR pointer with ours.
	mov bp, INTERRUPT_UD*FAR_PTR_SIZE
	mov bx, .on_unsupported_cpu
	cli
	xchg bx, [bp+FarPtr.offset]
	xchg ax, [bp+FarPtr.segment]	; NOTE: AX = 0 prior to here

	cpu 386

	mov eax, eax	; EAX only exists in 80386 and newer

	; Restore the previous #UD ISR.
	mov [bp+FarPtr.offset], bx
	mov [bp+FarPtr.segment], ax
	sti

.continue_80386_or_newer:
	; Record drive number.
	xor dh, dh
	push dx	; drive = DL, cur_head = 0

	; Query drive parameters.
	mov ah, BIOS_DISK_QUERY_PARAMS_FN
	int BIOS_DISK_SERVICE
	jnc .record_drive_params

.on_get_drive_params_failure:
	ERROR errmsg_cant_get_drive_params

.record_drive_params:
	; Record number of sectors per track.
	mov ax, cx
	and ax, 0x003F
	push ax	; sectors_per_track

	; Record cylinder count.
	shr cl, 6
	xchg ch, cl
	inc cx	; CX is currently the maximum cylinder number, so add 1 to get the
			; total number of cylinders.
	push cx	; n_cylinders

	; Record head count.
	xor dl, dl
	xchg dh, dl
	inc dx	; DX is currently the maximum head number, so add 1 to get the
			; total number of heads.
	push dx	; n_heads

	; Initialize state for read.
	mov ax, STAGE2_ADDR
	push ax	; cur_dest_addr = STAGE2_ADDR
	mov ax, STAGE2_SECTOR_COUNT
	push ax	; rem_sectors = STAGE2_SECTOR_COUNT
	xor ax, ax
	push ax	; cur_cylinder = 0
	inc ax
	push ax	; cur_sector = 1

	; Set up the stack frame base pointer.
	mov bp, sp

	; Seek to the first sector of stage 2.
	call mark_read	; NOTE: AX = 1

.read_stage2_sectors:
	mov di, 3	; DI is number of attempts allowed per call to BIOS_DISK_READ_FN

.try_read:
	xor ax, ax
	mov es, ax	; ES = 0x0000

	; Determine how many sectors we can read in one go. This is:
	;   min (MAX_SECTORS_PER_READ, rem_sectors,
	;          sectors_per_track - cur_sector + 1)
	mov ax, [bp+Frame.rem_sectors]
	mov cx, [bp+Frame.sectors_per_track]
	sub cx, [bp+Frame.cur_sector]
	inc cx
	cmp ax, cx
	jbe .le0
.gt0:
	mov ax, cx
.le0:
	cmp ax, MAX_SECTORS_PER_READ
	jbe .le1
.gt1:
	mov ax, MAX_SECTORS_PER_READ
.le1:

	; Set up remaining read parameters.
	mov cx, [bp+Frame.cur_cylinder]
	xchg ch, cl
	shl cl, 6
	or cl, [bp+Frame.cur_sector]
	mov dx, [bp+Frame.drive]	; DL = drive, DH = cur_head
	mov bx, [bp+Frame.cur_dest_addr]

	; Try read.
	mov ah, BIOS_DISK_READ_FN
	int BIOS_DISK_SERVICE
	jc .on_read_error
	test al, al	; NOTE: AL is number of sectors successfully read
	jz .on_read_error

.on_read_success:
	; Mark the read sectors.
	call mark_read	; NOTE: AH = 0 due to the successful call to
					;       BIOS_DISK_READ_FN.

	; Adjust destination address.
	mov dx, ax
	shl dx, LOG2_SECTOR_SIZE	; Scale by sector size
	add [bp+Frame.cur_dest_addr], dx

	; Adjust remaining sector count.
	sub [bp+Frame.rem_sectors], al
	jnz .read_stage2_sectors	; Continue reading if there are stage 2 sectors
								; remaining

.goto_stage2:
	; Jump to stage 2.
	cli	; We are going to shift the stack up to give the second stage more stack
		; space. This new stack overlaps the first 0x1C0 bytes of the first
		; stage loader. Therefore, this stack cannot be used until we are safely
		; in stage 2. Since an interrupt could write the stack, we clear IF.
	mov sp, stage2_stack_top
	jmp far 0:STAGE2_ADDR	; A near jump would be preferred, but apparently
							; some BIOS implementations set CS:IP to
							; 0x07C0:0x0000 on boot sector entry, so we can't
							; rely on CS being 0.

.on_read_error:
	dec di
	jnz .retry_read ; If this is the third time we have failed to read this
					; sector, give up. Otherwise, try the read again.

.abort_read:
	ERROR errmsg_read_failure

.retry_read:
	; Reset the disk controller and try again.
	mov dl, [bp+Frame.drive]
	mov ah, BIOS_DISK_RESET_FN
	int BIOS_DISK_SERVICE
	jmp .try_read


;-------------------------------------------------------------------------------
; void mark_read (u16 n)
;-------------------------------------------------------------------------------
;	Advances the read cursor by {n} disk sectors.
;
; Inputs
;	AX	n	The number of disk sectors to advance the cursor by (unsigned).
;
; Outputs: (none)
; Clobbers: BX, CX, DX
;-------------------------------------------------------------------------------
mark_read:
	; Adjust current sector number by number of sectors read.
	mov cx, [bp+Frame.cur_sector]
	add cx, ax
	cmp cx, [bp+Frame.sectors_per_track]
	jbe .update_sector

	; Carry sector number counter.
	mov cx, 1
	xor dx, dx
	mov dl, [bp+Frame.cur_head]
	inc dx
	cmp dx, [bp+Frame.n_heads]
	jb .update_head

	; Carry head number counter.
	xor dx, dx
	mov bx, [bp+Frame.cur_cylinder]
	inc bx
	cmp bx, [bp+Frame.n_cylinders]
	jb .update_cylinder

.on_cylinder_carry:
	ERROR errmsg_disk_too_small

.update_cylinder:
	mov [bp+Frame.cur_cylinder], bx
.update_head:
	mov [bp+Frame.cur_head], dl
.update_sector:
	mov [bp+Frame.cur_sector], cx
	ret


errmsg_unsupported_cpu			db 'CPU not supported', 0
errmsg_cant_get_drive_params	db 'disk drive params not accessible', 0
errmsg_disk_too_small			db 'boot disk too small', 0
errmsg_read_failure				db 'boot disk read failure', 0


	cpu 8086


	times STAGE1_EXPORTS_OFFSET-($-$$) db 0
stage2_stack_top:

;-------------------------------------------------------------------------------
; _Noreturn void die (const char *err_msg)
;-------------------------------------------------------------------------------
;	Prints the error string {err_msg} and then invokes INT 18h. This function
;	does not return.
;
; Inputs
;	DS:SI	err_msg	The The NUL-terminated ASCII error string.
;-------------------------------------------------------------------------------
die:
	push si

	; Print message prefix.
	mov si, die_msg_prefix
	call put_str

	; Print caller-provided message.
	pop si
	call put_str

	; Print message suffix.
	mov si, die_msg_suffix
	call put_str

	int BIOS_BOOT_FAIL_SERVICE

.loop:
	jmp .loop


;-------------------------------------------------------------------------------
; void put_str (const char *s)
;-------------------------------------------------------------------------------
; Prints the string {s}.
;
; Inputs
;	DS:SI	s	The NUL-terminated ASCII string to print.
;
; Outputs: (none)
; Clobbers: AX, BX, SI, DI, BP
;-------------------------------------------------------------------------------
put_str:
	mov bx, 0x0007	; NOTE: BX is preserved by Video Service functions

.loop:
	cld
	lodsb
	test al, al
	jz .end

	push si
	mov ah, BIOS_VIDEO_PUTCHAR_FN
	int BIOS_VIDEO_SERVICE
	pop si
	jmp .loop

.end:
	ret


die_msg_prefix	db `\anewos: error: `, 0
die_msg_suffix	db `\r\n\n`, 0


	times BOOT_SIGNATURE_OFFSET-($-$$) db 0
boot_signature	dw BOOT_SIGNATURE
