.text
	.align	2
	.globl	myrandom
myrandom:
	li	a5,-14671872
	lw	a0,256(a5)
	srai	a5,a0,8
	andi	a5,a5,255
	xor	a0,a5,a0
	ret
####################

.global _start
_start:
	
	 li sp, 0x20000
	.equ JTAG_UART, 0xFF201000
	.equ TIMER, 0xFF202000
	.equ TERMINAL_SIZE, 50
	.equ SPACE_CHAR, 0x20
	.equ BACKSPACE_CHAR, 0x08
	.equ CARRIAGE_RETURN_CHAR, 0x0D
	.equ GAME_OVER_STRING_SIZE, 9
	
MAIN:
	
	# Displaying game string to start
	la a0, GAME_STRING
	li a1, TERMINAL_SIZE
	call display_string
	
	# Inits
	call start_1s_timer
	la s0, TIMER
	la s1, GAME_STRING
	li s2, SPACE_CHAR
	li s3, 0 # game counter
	
	## INTERRUPTS ##
	# Tells device (UART) to issue interrupts
	la a0, JTAG_UART
	li a1, 0x1
    sw a1, 4(a0)
	
	# Tell timer to issue interrupts
	# (already done in start_1s_timer)
	
	# handler address
	la a1, handler
    csrrw x0, mtvec, a1
	
	# Tell the CPU to accept interrupt requests from IRQ24 when interrupts are enabled
    # set bit 24 of mie to 1. and same for IRQ16 (timer)
    li a1, 0x01010000   
    csrrs x0, mie, a1
	
    # Tell the CPU to accept interrupts
    # set bit 3 (MIE) of mstatus to 1
    li  a1, 0x8
    csrrs x0, mstatus, a1
	
	GAME_LOOP:
		
		# lose, iff after user input is processed, we STILL
		# have a character (not a space) in the first slot
		lb a1, 0(s1)
		bne a1, s2, GAME_OVER
		
		# game counter (counts polls of UART and timer)
		addi s3, s3, 1
		
		j GAME_LOOP
		
	GAME_OVER:
		la a0, GAME_OVER_STRING
		li a1, GAME_OVER_STRING_SIZE
		call display_string
		
		# game counter for hex display (score is roughly num of cycles spent)
		mv a0, s3
		call HEXDISPLAY
		
		# disable interrupts
		li  a1, 0x0
    	csrrs x0, mstatus, a1
		
	FEVER:
		j FEVER


handler:   
	
	# technically should save ALL registers in interrupts, but we're careful about using no temps in main loop!
	# therefore saving only a0 and a1
	
	# prologue
	addi sp, sp, -4
	sw ra, 0(sp)
	
	# saving a0 and a1
	addi sp, sp, -8            
    sw a0, 0(sp)
    sw a1, 4(sp)
	
	# inits
	la t0, JTAG_UART
	la t1, GAME_STRING
	li t2, TERMINAL_SIZE
	li t6, SPACE_CHAR
	
	## check interrupt source/cause
	lw    t3, 4(t0)   # read the status register
    andi  t3, t3, 0x100 # is bit RIP 1?
    beq   t3, x0, TIMER_handler
	
	# UART interrupts (receiving chars)
	UART_handler:
		lw t0, 0(t0) # this also clears the IRQ request line (AUTOMATIC)                         
		andi t4, t0, 0xff  # a character was received, copy the lower 8 bits to t0

		# check for cheating (spaces not allowed!)
		beq t4, t6, finished_replacing

		# search string and replace all entries with spaces
		replace_with_spaces:

			# if (string_byte == user_input) -> replace
			lb t5, 0(t1)
			bne t4, t5, continue
			sb t6, 0(t1)

			# else, continue
			continue:
				addi t1, t1, 1
				addi t2, t2, -1

			bgt t2, zero, replace_with_spaces

		finished_replacing:	
			#restroing a0 and a1
			lw a1, 4(sp)
			lw a0, 0(sp)
			addi sp, sp, +8
			
			# epilogue
			lw ra, 0(sp)
			addi sp, sp, 4
			
			mret     

	# timer interrupts (shifting string)
	TIMER_handler:
	
		# shift
		call generate_random_char # rand num generation
		call shift_game_string # shift game string
		
		# display new game string
		la a0, GAME_STRING
		li a1, TERMINAL_SIZE
		call display_string 
		
		# reset flag on shifts
		sw x0, 0(s0)
		
		#restoring a0 and a1
		lw a1, 4(sp)
      	lw a0, 0(sp)
		addi sp, sp, +8
		
		# epilogue
		lw ra, 0(sp)
		addi sp, sp, 4
		mret


shift_game_string:
	
	# +2 because we shift a char AND a space each time
	la t0, GAME_STRING
	li t1, TERMINAL_SIZE+2
	
	# prepare the new entries to our string
	sb a0, TERMINAL_SIZE(t0)
	li t3, SPACE_CHAR
	sb t3, TERMINAL_SIZE+1(t0)
	
	# i+2 value goes in i (we shift in two's)
	shift_string:
		lb t2, 2(t0)
		sb t2, 0(t0)
		addi t0, t0, 1
		addi t1, t1, -1
		bgt t1, zero, shift_string
		
	ret

display_string:
	
	la t0, JTAG_UART
	mv t1, a0 # string addr
	mv t2, a1 # string size
	
	transmit_to_terminal:
		
		# First wait for TX to be available bcuz CPU is faster than baud rate
		wait:
			lw t4, 4(t0) # check queue is not full 
			srli t4, t4, 16 # upper 16 bits is FIFO count
			beq t4, zero, wait # if zero, TX is busy

		# now that there is an empty slot in the FIFO queue, populate it
		lb t3, 0(t1) # take byte in string 
		sw t3, 0(t0) # send it to terminal
		addi t1, t1, 1 # increment string index
		addi t2, t2, -1 # decrement string size counter
		bgt t2, x0, transmit_to_terminal
		
		## REMOVE IF THIS CAUSES TROUBLE ##
		# carriage return for aesthetics
		li t4, CARRIAGE_RETURN_CHAR
		sw t4, 0(t0)
		
	ret

generate_random_char:
	
	# prologue
	addi sp, sp, -4
	sw ra, 0(sp)
	
	# obtain the random value, and turn it into a random digit
	rand_gen:
		call myrandom 
		andi a0, a0, 0xF
		li t1, 9
		bgt a0, t1, rand_gen
		
	# we have a number between 0 and 9, add 48 to construct it to ASCII
	add a0, a0, 48
	
	# epilogue
	lw ra, 0(sp)
	addi sp, sp, 4
	ret
	

start_1s_timer:

	# 25000000 clock cycles is 0.25s (100MHz CPU)
	la t0, TIMER                  
   	la t1, 25000000
   
   	# initalize periodl
    li t2, 0xFFFF
    and t2, t1, t2
    sw t2, 8(t0)                          
   
   	# initialize periodh
    li t2, 0xFFFF0000
    and t2, t1, t2
    srli t2, t2, 16
    sw t2, 12(t0)
 
 	# start timer in continuous-count WITH interrupts mode (by enabling ITO bit)
    li t1, 7
    sw t1, 4(t0)
			
	ret

.text
	.align 2
	.globl	HEXDISPLAY
HEXDISPLAY:
 	
	# Changed this to 24-bit display (lab was wrong)
	lui     a4, %hi(hexseg7)    # top 16 bits
	addi    a4, a4, %lo(hexseg7) # bottom 16 bits 

	# a5 is for first 4 bytes
	li      a5, 0

	# Byte 0
	andi    t0, a0, 0xF
	add     t0, a4, t0
	lbu     t0, 0(t0)
	or      a5, a5, t0 # adding masked bits to the end

	# Byte 1 (shifted by 8)
	srli    t1, a0, 4
	andi    t1, t1, 0xF
	add     t1, a4, t1
	lbu     t1, 0(t1)
	slli    t1, t1, 8
	or      a5, a5, t1

	# Byte 2 (shifted by 16)
	srli    t2, a0, 8
	andi    t2, t2, 0xF
	add     t2, a4, t2
	lbu     t2, 0(t2)
	slli    t2, t2, 16
	or      a5, a5, t2

	# Byte 3 (shifted by 24)
	srli    t3, a0, 12
	andi    t3, t3, 0xF
	add     t3, a4, t3
	lbu     t3, 0(t3)
	slli    t3, t3, 24
	or      a5, a5, t3

	# a6 is for last 2 bytes
	li      a6, 0

	# Byte 0
	srli    t4, a0, 16
	andi    t4, t4, 0xF
	add     t4, a4, t4
	lbu     t4, 0(t4)
	or      a6, a6, t4

	# Byte 1 (shifted by 8)
	srli    t5, a0, 20
	andi    t5, t5, 0xF
	add     t5, a4, t5
	lbu     t5, 0(t5)
	slli    t5, t5, 8
	or      a6, a6, t5

	# Actually writing it to the HEX display
	li      t6, -14680064           # 0xFF200000
	sw      a5, 32(t6)              # first 4 bytes 0xFF200020
	sh      a6, 48(t6)              # last two bytes @ 0xFF200030 (lower 16 bits, hw)

	ret

.data
	.align 2
hexseg7:
	.ascii	"?\006[Ofm}\007\177gw|9^yq"

GAME_STRING: .skip TERMINAL_SIZE, SPACE_CHAR
.align 4
GAME_OVER_STRING: .ascii "GAME OVER"