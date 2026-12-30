# Implementation status: deepiri-metal-omelette

This document records what landed for DBIS v0.4. It is a completion report,
not an aspirational plan. Earlier drafts described a shell-based VM and `.diva`
source examples; neither exists in the merged tree. All executable logic is
pure Diva, and examples are DBIS assembly (`.dbis`).

## Phases delivered

| Phase | Deliverable | Files | Status |
|-------|-------------|-------|--------|
| 1 | Canonical ISA | `dbis/isa.diva` | Delivered |
| 2 | VM core | `vm/machine.diva` | Delivered |
| 3 | VM tests and program encoders | `vm/progs.diva`, `vm/omelette.diva`, `vm/tests.diva`, `vm/test_suite.diva`, `vm/benchmarks.diva` | Delivered |
| 4 | Assembler | `dbis/asm_lib.diva`, `tools/assembler.diva` | Delivered |
| 5 | Disassembler | `dbis/disasm_lib.diva`, `tools/disassembler.diva` | Delivered |
| 6 | CLI, debugger, REPL | `cli/omelette.diva`, `cli/session.diva`, `cli/omelette_lib.diva`, `tools/debugger.diva`, `tools/debugger_lib.diva`, `tools/repl.diva`, `tools/repl_lib.diva` | Delivered |
| 7 | Examples and fixtures | `dbis/examples/*.dbis`, `bin/*.bin` | Delivered |
| 8 | Gates | `tests/vm.sh`, `tests/tools.sh`, `tests/cli.sh`, `tests/programs.sh`, `tests/analysis.sh`, `tests/debugger_ux.sh`, `tests/docs.sh` | Delivered |
| 9 | Reference tools and docs | `dbis/{opcodes,spec,errors,memory,ascii,lib}.diva`, `vm/{registers,state,boot,emulator}.diva`, `README.md`, `README.diva`, `dbis/spec.md`, `docs/architecture.md` | Delivered |
| 10 | CI | `.github/workflows/ci.yml` | Delivered |

## Canonical encoding

All bytes are 0..255; registers are 4-bit fields packed as `(rd << 4) | rs`.

| Form | Layout | Opcodes |
|------|--------|---------|
| none | `op` | NOP, HALT, RET, PUSHF, YIELD |
| register | `op, r` | NOT, NEG, PUSH, POP, FREE, IN, OUT, RECV |
| packed pair | `op, (rd<<4)\|rs` | MOV, LOAD, STORE, ADD..XOR, CMP, TEST, SPAWN, SEND |
| reg + immediate | `op, r, imm` | MOVI, LOADI, STOREI, CMPI, PUSHI, MALLOC, JOIN |
| address | `op, addr` | JMP, JZ, JNZ, JG, JL, JGE, JLE, CALL, JC, JNC |
| pair + length | `op, (rd<<4)\|rs, len` | OUTS, COPY |
| syscall | `op, id` | SYS |

`isa_operand_bytes()` is the logical operand count; `isa_encoding_bytes()` is
the number of operand bytes the VM skips after the opcode.

## Opcodes (50)

Every opcode below is implemented in `vm/machine.diva` and validated by
`tests/vm.sh` (`VMCORE OK 50/50 OPCODES`) and `tests/tools.sh` (assembler and
disassembler coverage).

| hex | dec | Mnemonic | Status |
|-----|-----|----------|--------|
| 0x00 | 0 | NOP | Delivered |
| 0x01 | 1 | HALT | Delivered |
| 0x02 | 2 | MOV | Delivered |
| 0x03 | 3 | MOVI | Delivered |
| 0x04 | 4 | LOAD | Delivered |
| 0x05 | 5 | STORE | Delivered |
| 0x06 | 6 | LOADI | Delivered |
| 0x07 | 7 | STOREI | Delivered |
| 0x10 | 16 | ADD | Delivered |
| 0x11 | 17 | SUB | Delivered |
| 0x12 | 18 | MUL | Delivered |
| 0x13 | 19 | DIV | Delivered |
| 0x14 | 20 | MOD | Delivered |
| 0x15 | 21 | SHL | Delivered |
| 0x16 | 22 | SHR | Delivered |
| 0x17 | 23 | AND | Delivered |
| 0x18 | 24 | OR | Delivered |
| 0x19 | 25 | XOR | Delivered |
| 0x1A | 26 | NOT | Delivered |
| 0x1B | 27 | NEG | Delivered |
| 0x20 | 32 | CMP | Delivered |
| 0x21 | 33 | TEST | Delivered |
| 0x22 | 34 | CMPI | Delivered |
| 0x30 | 48 | JMP | Delivered |
| 0x31 | 49 | JZ | Delivered |
| 0x32 | 50 | JNZ | Delivered |
| 0x33 | 51 | JG | Delivered |
| 0x34 | 52 | JL | Delivered |
| 0x35 | 53 | JGE | Delivered |
| 0x36 | 54 | JLE | Delivered |
| 0x37 | 55 | CALL | Delivered |
| 0x38 | 56 | RET | Delivered |
| 0x39 | 57 | JC | Delivered |
| 0x3A | 58 | JNC | Delivered |
| 0x40 | 64 | PUSH | Delivered |
| 0x41 | 65 | POP | Delivered |
| 0x42 | 66 | PUSHI | Delivered |
| 0x43 | 67 | PUSHF | Delivered |
| 0x50 | 80 | IN | Delivered (simulated input buffer) |
| 0x51 | 81 | OUT | Delivered |
| 0x52 | 82 | OUTS | Delivered |
| 0x53 | 83 | SYS | Delivered (ids 0-7) |
| 0x60 | 96 | MALLOC | Delivered (first-fit allocator) |
| 0x61 | 97 | FREE | Delivered (releases a live block) |
| 0x62 | 98 | COPY | Delivered |
| 0x70 | 112 | SPAWN | Delivered (cooperative) |
| 0x71 | 113 | YIELD | Delivered (cooperative) |
| 0x72 | 114 | JOIN | Delivered (cooperative) |
| 0x73 | 115 | SEND | Delivered (cooperative mailbox) |
| 0x74 | 116 | RECV | Delivered (cooperative mailbox) |

## State and traps

- Registers: R0-R15, 8-bit.
- Flags: Z=1, C=2, N=4, P=8; CMP/CMPI/TEST update them.
- RAM: 256 bytes; program is a separate vector indexed by PC.
- Stack: SP starts at 255, grows down; empty at 255, full at 0.
- Heap: first-fit from 224; FREE releases a live block for reuse.
- Agents: 8 slots, slot 0 main, cooperative round-robin.
- Traps: 90 divide by zero, 91 stack underflow, 92 stack overflow, 93 memory
  bounds, 94 bad opcode, 95 bad agent id, 96 empty input/mailbox, 97 timeout.

## File map

| Area | Files |
|------|-------|
| ISA | `dbis/isa.diva` |
| VM | `vm/machine.diva`, `vm/progs.diva` |
| VM gates | `vm/omelette.diva`, `vm/tests.diva`, `vm/test_suite.diva`, `vm/benchmarks.diva` |
| VM views | `vm/boot.diva`, `vm/registers.diva`, `vm/state.diva`, `vm/emulator.diva` |
| Assembler | `dbis/asm_lib.diva`, `tools/assembler.diva` |
| Disassembler | `dbis/disasm_lib.diva`, `tools/disassembler.diva` |
| CLI | `cli/omelette.diva`, `cli/session.diva`, `cli/omelette_lib.diva` |
| Debugger | `tools/debugger.diva`, `tools/debugger_lib.diva` |
| REPL | `tools/repl.diva`, `tools/repl_lib.diva` |
| Reference | `dbis/opcodes.diva`, `dbis/spec.diva`, `dbis/errors.diva`, `dbis/memory.diva`, `dbis/ascii.diva`, `dbis/lib.diva` |
| Examples | `dbis/examples/*.dbis` |
| Fixtures | `bin/*.bin` |
| Gates | `tests/vm.sh`, `tests/tools.sh`, `tests/cli.sh`, `tests/programs.sh`, `tests/analysis.sh`, `tests/debugger_ux.sh`, `tests/docs.sh` |
| CI | `.github/workflows/ci.yml` |

## Test gates

Run with the latest Diva driver:

```sh
export DIVA_ROOT=/path/to/diva
export DIVA_DRIVER=/tmp/diva-driver
bash tests/vm.sh
bash tests/tools.sh
bash tests/cli.sh
bash tests/programs.sh
bash tests/analysis.sh
bash tests/debugger_ux.sh
bash tests/docs.sh
```

Expected final markers:

- `VMCORE GATE OK`
- `TOOLS GATE OK`
- `CLI GATE OK`
- `PROGRAMS GATE OK`
- `ANALYSIS GATE OK`
- `DEBUGGER UX GATE OK`
- `DOCS GATE OK`

CI checks out `Team-Deepiri/diva` into `diva/`, builds the driver from its
bootstrap seed, and runs the same seven gates.

## Deferred work

- Wider immediates and addresses (16/32-bit), and a program larger than 256
  addressable bytes.
- A real stdin/stdout input path instead of a preloaded simulated input buffer.
- Stack/heap collision detection; the 32-byte heap still shares RAM with the
  stack and only checks 0..255 bounds.
- Preemptive or multicore agents; the current scheduler is cooperative and
  single-process.
- Hosted hardware execution; the VM is an interpreter.
- Object format, linker, debug information and source-level debugger mapping.
