# DBIS: Deepiri Binary Instruction Set v0.4

DBIS is the tiny register-based bytecode that `deepiri-metal-omelette` executes.
The canonical machine-readable definition is `dbis/isa.diva`; the executable
semantics are in `vm/machine.diva`. This document must agree with both.

## Design goals

- Register-based, with 16 general-purpose 8-bit registers.
- Compact variable-length encoding: one opcode byte, then 0-2 operand bytes.
- Deterministic execution with explicit trap codes.
- Cooperative agents for Deepiri-style concurrent programs without OS threads.
- A toolchain and VM that are themselves written in pure Diva.

## Machine model

### Registers and state

| State | Width | Notes |
|-------|-------|-------|
| `R0-R15` | 8 bits each | General purpose |
| `PC` | integer | Index into the separate program byte vector |
| `SP` | integer | Stack pointer; reset value 255 |
| `FLAGS` | 4 bits used | `Z=1 C=2 N=4 P=8` |
| agent slots | 8 | Slot 0 is main; slots 1-7 can be spawned |
| `om_steps` | integer | Instruction counter for the step limit |
| `om_error` | integer | 0 normally, otherwise a trap code 90-97 |

Registers, RAM, stack bytes, mailbox bytes and flags are unsigned 8-bit values.
Writes wrap modulo 256.

### Memory

```
program vector   separate byte vector, indexed by PC, not part of RAM
RAM              256 bytes, addresses 0-255, values 0-255
stack            same RAM array; SP starts 255, push stores at --SP
heap             same RAM array; first-fit allocator starts at 224
input buffer     4096 bytes, consumed by IN
output buffer    4096 bytes, appended by OUT/OUTS/SYS
mailboxes        8 slots x 8 bytes, addressable for slots 1-7
agent state      separate PC, flags, runnable flag and 16-register file per slot
```

- **Stack:** empty when `SP == 255`; a push decrements `SP` and stores at the new
  `SP`. Pushing when `SP == 0` traps 92; popping/RET when `SP == 255` traps 91.
  The usable stored range is 0..254.
- **Heap:** the heap occupies RAM 224..255. `MALLOC` of size 0 returns 224
  without allocating. A nonzero `MALLOC` first-fits a free block large enough
  for the request, splitting any remainder, otherwise it bumps the heap top.
  `FREE` takes the start address of a live block, marks it free, coalesces
  adjacent free blocks, and retracts the heap top when the last block is free.
  `FREE` of any other address, including a double free, traps 93. There is no
  stack/heap collision guard beyond the 0..255 checks.
- **LOAD/STORE bounds:** `LOAD` from an out-of-range address reads 0. `STORE` to
  an out-of-range address is ignored. `LOADI`/`STOREI` addresses come from an
  immediate byte and are therefore always 0..255. `COPY`, `OUTS` and `SYS 2` trap
  93 when their address plus length exceeds 256.
- **Jump bounds:** a branch or call target at or beyond the program length traps
  93 before it is taken.

## Instruction encoding

All bytes are integers 0..255.

| Form | Encoding | Length |
|------|----------|--------|
| no operand | `op` | 1 byte |
| one register | `op, reg` | 2 bytes |
| packed register pair | `op, (rd << 4) \| rs` | 2 bytes |
| register + immediate | `op, reg, imm` | 3 bytes |
| address | `op, addr` | 2 bytes |
| packed pair + length | `op, (rd << 4) \| rs, len` | 3 bytes |
| syscall | `op, syscall_id` | 2 bytes |

Register numbers are 0..15. In a packed byte the high nibble is `rd`, the low
nibble is `rs`. Immediates, lengths, syscall ids, agent ids and jump addresses
are one byte.

Two related counts are exposed by `dbis/isa.diva`:

- `isa_operand_bytes(op)` - logical operands an assembler/disassembler prints.
- `isa_encoding_bytes(op)` - operand bytes after the opcode that the VM consumes
  while advancing `PC`.

They differ for packed pairs: one wire byte, two logical operands.

## Opcodes

### Core moves and memory

| Op | Hex | Mnemonic | Operands | Encoding | Effect |
|----|-----|----------|----------|----------|--------|
| 0 | 0x00 | NOP | - | `op` | Do nothing |
| 1 | 0x01 | HALT | - | `op` | Retire child or stop main |
| 2 | 0x02 | MOV | `Rd, Rs` | pair | `Rd = Rs` |
| 3 | 0x03 | MOVI | `Rd, imm` | reg+imm | `Rd = imm` |
| 4 | 0x04 | LOAD | `Rd, Rs` | pair | `Rd = RAM[Rs]` |
| 5 | 0x05 | STORE | `Rd, Rs` | pair | `RAM[Rd] = Rs` |
| 6 | 0x06 | LOADI | `Rd, addr` | reg+imm | `Rd = RAM[addr]` |
| 7 | 0x07 | STOREI | `Rd, val` | reg+imm | `RAM[Rd] = val` |

### Arithmetic, logic and comparison

| Op | Hex | Mnemonic | Operands | Encoding | Effect |
|----|-----|----------|----------|----------|--------|
| 16 | 0x10 | ADD | `Rd, Rs` | pair | `Rd = Rd + Rs` (mod 256) |
| 17 | 0x11 | SUB | `Rd, Rs` | pair | `Rd = Rd - Rs` (mod 256) |
| 18 | 0x12 | MUL | `Rd, Rs` | pair | `Rd = Rd * Rs` (low 8 bits) |
| 19 | 0x13 | DIV | `Rd, Rs` | pair | `Rd = Rd / Rs`; trap 90 if `Rs == 0` |
| 20 | 0x14 | MOD | `Rd, Rs` | pair | `Rd = Rd % Rs`; trap 90 if `Rs == 0` |
| 21 | 0x15 | SHL | `Rd, Rs` | pair | `Rd = Rd << (Rs mod 8)` |
| 22 | 0x16 | SHR | `Rd, Rs` | pair | `Rd = Rd >> (Rs mod 8)` |
| 23 | 0x17 | AND | `Rd, Rs` | pair | Bitwise AND |
| 24 | 0x18 | OR | `Rd, Rs` | pair | Bitwise OR |
| 25 | 0x19 | XOR | `Rd, Rs` | pair | Bitwise XOR |
| 26 | 0x1A | NOT | `Rd` | register | `Rd = ~Rd` (8-bit) |
| 27 | 0x1B | NEG | `Rd` | register | `Rd = -Rd` (two's complement) |
| 32 | 0x20 | CMP | `Rd, Rs` | pair | Set flags from `Rd - Rs` |
| 33 | 0x21 | TEST | `Rd, Rs` | pair | Set Z/P from `Rd & Rs` |
| 34 | 0x22 | CMPI | `Rd, imm` | reg+imm | Set flags from `Rd - imm` |

Arithmetic instructions do **not** update flags.

### Control flow

| Op | Hex | Mnemonic | Operand | Effect |
|----|-----|----------|---------|--------|
| 48 | 0x30 | JMP | `addr` | `PC = addr` |
| 49 | 0x31 | JZ | `addr` | Jump if `Z == 1` |
| 50 | 0x32 | JNZ | `addr` | Jump if `Z == 0` |
| 51 | 0x33 | JG | `addr` | Jump if `Z == 0 && N == 0` |
| 52 | 0x34 | JL | `addr` | Jump if `N == 1` |
| 53 | 0x35 | JGE | `addr` | Jump if `N == 0` |
| 54 | 0x36 | JLE | `addr` | Jump if `Z == 1 \|\| N == 1` |
| 55 | 0x37 | CALL | `addr` | Push `PC`, then `PC = addr` |
| 56 | 0x38 | RET | - | `PC = pop()` |
| 57 | 0x39 | JC | `addr` | Jump if `C == 1` |
| 58 | 0x3A | JNC | `addr` | Jump if `C == 0` |

### Stack

| Op | Hex | Mnemonic | Operands | Effect |
|----|-----|----------|----------|--------|
| 64 | 0x40 | PUSH | `Rs` | `--SP; RAM[SP] = Rs` |
| 65 | 0x41 | POP | `Rd` | `Rd = RAM[SP]; SP++` |
| 66 | 0x42 | PUSHI | `Rd, imm` | `--SP; RAM[SP] = imm`; the encoded `Rd` is ignored |
| 67 | 0x43 | PUSHF | - | Push the flags byte |

### I/O

| Op | Hex | Mnemonic | Operands | Effect |
|----|-----|----------|----------|--------|
| 80 | 0x50 | IN | `Rd` | Read next simulated input byte; trap 96 when exhausted |
| 81 | 0x51 | OUT | `Rs` | Append `Rs` to output |
| 82 | 0x52 | OUTS | `Rd, Rs, len` | Output `len` bytes from `RAM[R[Rd]]` |
| 83 | 0x53 | SYS | `id` | System call 0-7 |

### Memory allocation and copy

| Op | Hex | Mnemonic | Operands | Effect |
|----|-----|----------|----------|--------|
| 96 | 0x60 | MALLOC | `Rd, size` | Allocate `size` bytes; `Rd` is the block start; trap 93 on overrun |
| 97 | 0x61 | FREE | `Rs` | Release the live block starting at `Rs`; trap 93 if `Rs` is not a live start |
| 98 | 0x62 | COPY | `Rd, Rs, len` | Copy `len` bytes in RAM; trap 93 on bounds |

### Agents

| Op | Hex | Mnemonic | Operands | Effect |
|----|-----|----------|----------|--------|
| 112 | 0x70 | SPAWN | `Rd, Raddr` | Create child at `PC = R[Raddr]`; `Rd = slot` |
| 113 | 0x71 | YIELD | - | Switch to next runnable agent |
| 114 | 0x72 | JOIN | `Rd, id` | Wait for child, or `Rd = child R0` |
| 115 | 0x73 | SEND | `Rid, Rval` | Push `R[Rval]` to mailbox `R[Rid]` |
| 116 | 0x74 | RECV | `Rd` | Pop own mailbox into `Rd` |

## Flags

`Z` is set when the result is zero. `C` is set by `CMP`/`CMPI` when the first
operand is less than the second unsigned byte. `N` is bit 7 of the 8-bit
difference. `P` is 1 when the number of set bits in the result is odd.

- `CMP Rd, Rs` and `CMPI Rd, imm` set all four flags from `Rd - source`.
- `TEST Rd, Rs` sets `Z` and `P` from `Rd & Rs`; `C` is 0 and `N` is not set.

`JG`/`JL`/`JGE`/`JLE` still read `Z` and `N`. Those signed-style tests can alias
when the 8-bit difference crosses the sign-bit boundary. `JC` and `JNC` read
`C`, which `CMP`/`CMPI` set from the true unsigned borrow, so unsigned compares
should use `JC`/`JNC`.

## Traps

`om_step()` returns `1` when the machine halts, `0` while runnable, and `-code`
on a trap. `om_error_get()` returns the positive code.

| Code | Name | Raised by |
|------|------|-----------|
| 90 | Divide by zero | `DIV`, `MOD` with a zero divisor |
| 91 | Stack underflow | `POP` or `RET` when `SP == 255` |
| 92 | Stack overflow | `PUSH`, `PUSHI` or `CALL` when `SP == 0` |
| 93 | Memory bounds | `MALLOC` overrun; invalid `FREE`; `COPY`/`OUTS`/`SYS 2` past 255; jump/call past program; mailbox full |
| 94 | Bad opcode | Unknown opcode; truncated instruction; unknown `SYS` id |
| 95 | Bad agent id | `JOIN` invalid/current; `SEND` target 0 or 8-15; `SPAWN` with no free slot |
| 96 | Empty | `IN` with no input left; `RECV` on an empty or main mailbox |
| 97 | Timeout | `om_run` step limit reached before halt or end of program |

## SYS calls

| Id | Effect |
|----|--------|
| 0 | Halt the current agent (same as `HALT`) |
| 1 | Append `R0` as one byte to output |
| 2 | Append `R1` bytes from `RAM[R0]` to output; trap 93 on bounds |
| 3 | Append `R0` as unsigned decimal ASCII to output |
| 4 | Print remaining free heap bytes as unsigned decimal (`32 - live`) |
| 5 | Print live allocated heap bytes as unsigned decimal |
| 6 | Set `R0` to remaining free heap bytes |
| 7 | Set `R0` to remaining input bytes, wrapped to 8 bits |

Any other id traps 94.

## Agent semantics

- There are 8 slots. Slot 0 is main and is runnable at reset.
- `SPAWN Rd, Raddr` searches slots 1-7 for a non-runnable slot, copies the
  current 16-register file and flags into it, sets its PC from `R[Raddr]`, marks
  it runnable, and writes the slot number to `Rd`. No free slot traps 95.
- `YIELD` saves the current agent and switches to the next runnable slot in
  round-robin order. If no other slot is runnable, the current agent continues.
- `HALT` in a child marks it non-runnable and switches. `HALT` in main sets the
  machine halted.
- `JOIN Rd, id` validates `id` (1-7, not the current agent). If the target is
  still runnable, the JOIN instruction is re-executed after a switch; otherwise
  `Rd` receives the target's `R0`.
- `SEND Rid, Rval` pushes one byte to mailbox `R[Rid]`. Mailboxes hold 8 bytes;
  a full mailbox traps 93. Slot 0 cannot be a target.
- `RECV Rd` pops the current agent's own mailbox. An empty mailbox traps 96;
  main cannot receive.
- Agents share RAM, output, input and the program vector. They have separate PC,
  flags and registers. Scheduling is cooperative and single-process.

## Assembler syntax

```asm
# hash or // comments
START:
    MOVI R0, 0x10      # decimal or hex immediate, 0..255 after truncation
    MOVI R1, 1
    ADD  R0, R1        # register-register
    ADD  R0, 2         # pseudo: MOVI R15, 2 ; ADD R0, R15
    CMPI R0, 18
    JZ   DONE
    JMP  START
DONE:
    OUT  R0
    HALT
```

- Mnemonics are case-insensitive; registers are `R0`-`R15`.
- Labels are identifiers ending in `:`, resolved in two passes.
- `.dbis` is accepted as a no-op directive.
- Jump/call targets may be labels or integer byte offsets.
- Pseudo-immediates: `MOV Rd, imm` -> `MOVI`; `CMP Rd, imm` -> `CMPI`;
  `ADD/SUB/MUL/DIV/MOD/SHL/SHR/AND/OR/XOR Rd, imm` -> `MOVI R15, imm` followed
  by the register-register form. `R15` is reserved for this expansion.
- The output is raw bytecode; there is no header or container.

## Examples

`dbis/examples/ping.dbis`:

```asm
MOVI R0, 80
OUT R0
MOVI R0, 105
OUT R0
MOVI R0, 110
OUT R0
MOVI R0, 103
OUT R0
HALT
```

Bytes: `03 00 50 51 00 03 00 69 51 00 03 00 6e 51 00 03 00 67 51 00 01`
(21 bytes). It outputs `Ping`.

`dbis/examples/add.dbis`:

```asm
MOVI R0, 5
MOVI R1, 3
ADD R0, R1
OUT R0
HALT
```

Bytes: `03 00 05 03 01 03 10 01 51 00 01` (11 bytes). It outputs byte value 8.

## Execution model

1. Reset registers, RAM, buffers, agent slots and step counter; `PC = 0`,
   `SP = 255`, `FLAGS = 0`, heap top 224, main runnable.
2. `om_load` copies the program bytes into the separate program vector.
3. Fetch the opcode at `PC`, validate it, and advance `PC`.
4. Fetch the encoded operands and execute exactly one instruction.
5. Repeat until `HALT` halts main, `PC` runs past the end of the program, a trap
   occurs, or the step limit is reached. Running past the end halts cleanly;
   jumping or calling past the end traps 93.

## Version history and limitations

- v0.1: stack-based, one-byte opcodes, basic operations.
- v0.2: control flow and I/O.
- v0.3: register-based encoding, 48 opcodes, flags, agents, memory operations.
- v0.4: `JC`/`JNC`, first-fit heap with `FREE` reuse, `SYS 4-7` heap/input counters.

Known limits of v0.4:

- Values, immediates, lengths and addresses are 8-bit; RAM is 256 bytes.
- Input is a preloaded simulated buffer; there is no live stdin path in the VM.
- The heap is 32 bytes (224..255). There is still no stack/heap collision guard
  beyond the 0..255 checks.
- Agents are cooperative and single-process; there is no preemption.
- `JG`/`JL`/`JGE`/`JLE` still read `Z`/`N`; use `JC`/`JNC` for unsigned order.
- `SYS 7` writes remaining input into 8-bit `R0`, so counts above 255 wrap.
- The VM interprets DBIS bytecode and does not execute native hardware.
