; -*- mode: nasm -*-
; Bootloader Stage 2

%include "common.mac"


%assign CR0_PE	0


%assign SEG_IDX_NULL			0
%assign SEG_IDX_KERNEL_TEXT		1
%assign SEG_IDX_KERNEL_DATA		2
%assign SEG_IDX_KERNEL_STACK	3


%assign SEL_TABLE_GDT	0
%assign SEL_TABLE_LDT	1

%assign PRIV_LEVEL_0	0
%assign PRIV_LEVEL_1	1
%assign PRIV_LEVEL_2	2
%assign PRIV_LEVEL_3	3

%define SELECTOR(index,table,rpl) ((index<<3)|(table<<2)|rpl)


%assign PMODE_GEN_286	0
%assign PMODE_GEN_386	1

%assign SYSSEG_SUBTYPE_AVAIL_TSS	1
%assign SYSSEG_SUBTYPE_LDT			2
%assign SYSSEG_SUBTYPE_BUSY_TSS		3
%assign SYSSEG_SUBTYPE_CALL_GATE	4
%assign SYSSEG_SUBTYPE_TASK_GATE	5
%assign SYSSEG_SUBTYPE_INT_GATE		6
%assign SYSSEG_SUBTYPE_TRAP_GATE	7

%define SYS_SEGTYPE(pmode_gen,subtype) ((pmode_gen<<2)|subtype)

%assign EFFADDR_WIDTH_16	0
%assign EFFADDR_WIDTH_32	1

%assign EXPAND_DIR_UP	0
%assign EXPAND_DIR_DOWN	1

%assign DATA_PERM_R		0
%assign DATA_PERM_RW	1

%define DATA_SEGTYPE(effaddr_width,exp_dir,perm)                               \
	((effaddr_width<<5)|(2<<3)|(exp_dir<<2)|(perm<<1))

%assign REG_WIDTH_16	0
%assign REG_WIDTH_32	1

%assign PRIV_NONCONFORM	0
%assign PRIV_CONFORM	1

%assign CODE_PERM_X		0
%assign CODE_PERM_RX	1

%define EXEC_SEGTYPE(reg_width,priv_conform,perm)                              \
	((reg_width<<5)|(3<<3)|(priv_conform<<2)|(perm<<1))


%define ADDRSPACE(base,limit) ((base<<20)|limit)

%assign FLAT_ADDRSPACE	ADDRSPACE(0, 0xFFFFF)

%assign SEG_GRAN_1	0
%assign SEG_GRAN_4K	1

;-------------------------------------------------------------------------------
; seg_desc (base:limit, dpl, granularity, type, avl, present)
;-------------------------------------------------------------------------------
%macro SEG_DESC 4-6 0,1
	dw %1&0xFFFF					; Limit 15..0
	dw (%1>>20)&0xFFFF				; Base 15..0
	db (%1>>36)&0xFF				; Base 23..16
	db (%6<<7)|(%2<<5)|(%4&0x1F)	; Present, DPL, Type 4..0
	db (%3<<7)|((%4&0x20)<<1)|(%5<<4)|((%1>>16)&0xF)	; Granularity, Type 5,
														; AVL, Limit 19..16
	db %1>>44	; Base 31..24
%endmacro


	org STAGE2_ADDR

	cpu 386


;-------------------------------------------------------------------------------
; _Noreturn void start (void)
;-------------------------------------------------------------------------------
;	The second-stage loader entrypoint. On entry to this function, the CPU is
;	guaranteed to be an 80386 or newer. Also, the Interrupt Flag will be clear.
;-------------------------------------------------------------------------------
start:
	; Copy scratch GDT to final position at physical address 0.
	cld
	xor di, di
	mov es, di	; ES = 0x0000
	mov si, gdt_init
	mov cx, gdt_size
	rep movsw

	; Install GDT.
	lgdt [gdt_desc]

	; Switch to protected mode.
	mov eax, cr0
	or eax, 1<<CR0_PE
	mov cr0, eax

	; Clear prefetch queue and load CS.
	jmp SELECTOR(SEG_IDX_KERNEL_TEXT, SEL_TABLE_GDT, PRIV_LEVEL_0)\
	      :.continue_pmode_32

	bits 32

.continue_pmode_32:
	; Configure segment regsisters.
	mov ax, SELECTOR(SEG_IDX_KERNEL_DATA, SEL_TABLE_GDT, PRIV_LEVEL_0)
	mov ds, ax
	mov ax, SELECTOR(SEG_IDX_KERNEL_STACK, SEL_TABLE_GDT, PRIV_LEVEL_0)
	mov ss, ax

.loop:
	jmp .loop

	; TODO
	sti


gdt_desc:
	dw gdt_limit
	dd 0


	align 2, db 0
gdt_init:
.null:
	SEG_DESC FLAT_ADDRSPACE, PRIV_LEVEL_0, SEG_GRAN_4K, 0, 0, 0

.kernel_text:
	SEG_DESC	FLAT_ADDRSPACE,                                                \
				PRIV_LEVEL_0,                                                  \
				SEG_GRAN_4K,                                                   \
				EXEC_SEGTYPE(REG_WIDTH_32, PRIV_NONCONFORM, CODE_PERM_X)

.kernel_data:
	SEG_DESC	FLAT_ADDRSPACE,                                                \
				PRIV_LEVEL_0,                                                  \
				SEG_GRAN_4K,                                                   \
				DATA_SEGTYPE(EFFADDR_WIDTH_32, EXPAND_DIR_UP, DATA_PERM_RW)

.kernel_stack:
	SEG_DESC	FLAT_ADDRSPACE,                                                \
				PRIV_LEVEL_0,                                                  \
				SEG_GRAN_4K,                                                   \
				DATA_SEGTYPE(EFFADDR_WIDTH_32, EXPAND_DIR_DOWN, DATA_PERM_RW)

gdt_size	equ $-gdt_init
gdt_limit	equ gdt_size-1


	times LOADER_SIZE-($-$$) db 0
