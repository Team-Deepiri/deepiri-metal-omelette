# deepiri-metal-omelette

Deepiri's binary execution substrate: a register-based DBIS v0.4 virtual
machine, assembler, disassembler, debugger, REPL and CLI implemented in pure
Diva. Shell is used only for test gates and CI.

```
.dbis source --assembler--> DBIS bytecode --VM--> output
```

## Status

The VM, assembler, disassembler, CLI, debugger, REPL, examples and test gates
are all implemented and exercised by `tests/vm.sh`, `tests/tools.sh`,
`tests/cli.sh`, `tests/programs.sh`, `tests/analysis.sh`, `tests/debugger_ux.sh`
and `tests/docs.sh`. The `dbis/*.diva` and `vm/{registers,state,boot,emulator}.diva`
files are reference tools; they read the real ISA or run the real VM and print
what they find. `tests/docs.sh` checks those tools and `dbis/spec.md` against
DBIS v0.4.

## Architecture

```
dbis/examples/*.dbis
        |
        |  dbis/asm_lib.diva  (tools/assembler.diva, cli/omelette.diva asm)
        v
DBIS v0.4 byte vector  <-->  dbis/disasm_lib.diva  (tools/disassembler.diva)
        |
        |  vm/machine.diva  (om_load / om_step / om_run / om_run_program)
        v
R0-R15, PC, SP, FLAGS, 256-byte RAM, stack, heap, mailboxes, 8 agent slots
        |
        |  output buffer
        v
stdout / cli/omelette.diva run / tools/debugger.diva / tools/repl.diva
```

The encoded program is a separate byte vector indexed by `PC`; it is not stored
in the 256-byte RAM. See `docs/architecture.md` for the file map and data flow.

## Quick start with the latest Diva

Build a driver from the current `Team-Deepiri/diva` sources:

```sh
git clone https://github.com/Team-Deepiri/diva.git
cd diva

DI_STDLIB_DIR=$PWD/stdlib \
DIVA_NO_EXTERNAL=1 \
DI_RUNTIME_O=$PWD/bootstrap/runtime-linux-amd64.o \
  ./bootstrap/diva-linux-amd64 build "$PWD/compiler" /tmp/diva-driver
```

Clone this repository and run the VM gate or the VM self-test driver:

```sh
git clone https://github.com/Team-Deepiri/deepiri-metal-omelette.git
cd deepiri-metal-omelette

export DIVA_ROOT=/path/to/diva
export DIVA_DRIVER=/tmp/diva-driver

mkdir -p /tmp/om/build
: > /tmp/om/build/diva-native-exe
ROOT_DIR=/tmp/om DI_STDLIB_DIR=$DIVA_ROOT/stdlib \
  $DIVA_DRIVER run vm/omelette.diva
```

`diva run` writes its program to `$ROOT_DIR/build/diva-native-exe`; the empty
placeholder above keeps that path writable in a fresh directory.

Build the CLI once, then use its subcommands:

```sh
ROOT_DIR=/tmp/om DI_STDLIB_DIR=$DIVA_ROOT/stdlib \
  $DIVA_DRIVER build cli/omelette.diva
cp /tmp/om/build/diva-native-exe /tmp/om/omelette
export DI_STDLIB_DIR=$DIVA_ROOT/stdlib

/tmp/om/omelette --help
/tmp/om/omelette opcodes
/tmp/om/omelette asm   dbis/examples/add.dbis /tmp/add.bin
/tmp/om/omelette disasm /tmp/add.bin
/tmp/om/omelette run   /tmp/add.bin
/tmp/om/omelette run   dbis/examples/add.dbis
```

`run` assembles `.dbis` source on the fly; any other extension is loaded as raw
bytecode. `asm` writes raw bytes. `disasm` prints a listing. `debug` and `repl`
accept `--script <file>` and otherwise read commands from standard input.

```sh
# Debugger: break at byte 6, step, inspect registers/memory/stack, continue.
printf 'break 6\ncontinue\nstep\nregs\nmem 0 8\nstack\nwatch R0\nbacktrace\nstate\ncontinue\nquit\n' \
  > /tmp/debug.cmds
/tmp/om/omelette debug dbis/examples/add.dbis --script /tmp/debug.cmds

# REPL: load a program, step it, then run to completion.
printf '.load dbis/examples/fib.dbis\n.step\n.regs\n.run 100000\n.quit\n' \
  > /tmp/repl.cmds
/tmp/om/omelette repl --script /tmp/repl.cmds
```

Reference tools are run directly with the driver:

```sh
for f in dbis/opcodes.diva dbis/spec.diva dbis/errors.diva \
         dbis/memory.diva dbis/ascii.diva dbis/lib.diva \
         vm/boot.diva vm/registers.diva vm/state.diva vm/emulator.diva; do
  ROOT_DIR=/tmp/om DI_STDLIB_DIR=$DIVA_ROOT/stdlib $DIVA_DRIVER run "$f" || exit 1
done
```

## Components

| Component | Files | Status | What it does |
|-----------|-------|--------|--------------|
| ISA | `dbis/isa.diva` | Complete | Canonical opcode values, operand counts, encoding byte counts, names |
| VM core | `vm/machine.diva` | Complete | 50 opcodes, flags, stack, 256-byte RAM, SYS 0-7, first-fit heap, 8 cooperative agents, traps 90-97 |
| Program builders | `vm/progs.diva` | Complete | Encodes every VM test program from `dbis/isa.diva` |
| VM drivers | `vm/omelette.diva`, `vm/tests.diva`, `vm/test_suite.diva`, `vm/benchmarks.diva` | Complete | Opcode coverage, behavior, trap and benchmark gates |
| Reference VM views | `vm/boot.diva`, `vm/registers.diva`, `vm/state.diva`, `vm/emulator.diva` | Complete | Assert reset/load/run, register file, CPU flags/stack/PC, textual machine state |
| Assembler | `dbis/asm_lib.diva`, `tools/assembler.diva` | Complete | Two-pass labels, pseudo-immediates, raw `.bin` output, error reporting |
| Disassembler | `dbis/disasm_lib.diva`, `tools/disassembler.diva` | Complete | Canonical byte listing with addresses and operand decoding |
| CLI/session | `cli/omelette.diva`, `cli/session.diva`, `cli/omelette_lib.diva` | Complete | `run`, `asm`, `disasm`, `debug`, `repl`, `opcodes` |
| Debugger | `tools/debugger.diva`, `tools/debugger_lib.diva` | Complete | Breakpoints, step, registers, memory, stack, watch, backtrace, state |
| REPL | `tools/repl.diva`, `tools/repl_lib.diva` | Complete | `.load`, `.step`, `.regs`, `.run`, `.quit` |
| Reference tools | `dbis/opcodes.diva`, `spec.diva`, `errors.diva`, `memory.diva`, `ascii.diva`, `lib.diva` | Reference | Print ISA/spec/error/memory/ASCII/module data; print-only by design |
| Program catalog | `dbis/programs.diva` | Complete | Assembles and verifies all 26 example programs against expected byte output |
| Analysis tools | `tools/profiler.diva`, `tools/coverage.diva`, `tools/lint.diva` | Complete | Dynamic opcode histogram, static coverage decoder and DBIS linter/formatter |
| Examples | `dbis/examples/*.dbis` | Complete | 26 sources; the tools gate assembles all and the programs gate executes every one |
| Fixtures | `bin/*.bin` | Generated | Checked byte-for-byte by `tests/vm.sh` |
| Gates | `tests/vm.sh`, `tests/tools.sh`, `tests/cli.sh`, `tests/programs.sh`, `tests/analysis.sh`, `tests/debugger_ux.sh`, `tests/docs.sh` | Complete | Run VM, tools, CLI, example catalog, analysis tools, debugger/REPL UX and reference docs end to end |

## Canonical encoding

All bytes are integers 0..255. Registers are 4-bit fields in one packed byte:
`(rd << 4) | rs`.

| Form | Bytes after opcode | Layout | Used by |
|------|--------------------|--------|---------|
| none | 0 | `op` | NOP, HALT, RET, PUSHF, YIELD |
| register | 1 | `op, r` | NOT, NEG, PUSH, POP, FREE, IN, OUT, RECV |
| packed pair | 1 | `op, (rd<<4)\|rs` | MOV, LOAD, STORE, ADD..XOR, CMP, TEST, SPAWN, SEND |
| reg + immediate | 2 | `op, r, imm` | MOVI, LOADI, STOREI, CMPI, PUSHI, MALLOC, JOIN |
| address | 1 | `op, addr` | JMP, JZ, JNZ, JG, JL, JGE, JLE, CALL, JC, JNC |
| pair + length | 2 | `op, (rd<<4)\|rs, len` | OUTS, COPY |
| syscall | 1 | `op, syscall_id` | SYS |

`isa_operand_bytes()` reports logical operands (what an assembler/disassembler
prints); `isa_encoding_bytes()` reports operand bytes after the opcode (what the
VM uses to advance `PC`). A packed pair is two logical operands but one byte.

## Opcodes (50)

`hex` is the opcode byte; `dec` is the same value in decimal.

| hex | dec | Mnemonic | Form | Semantics |
|-----|-----|----------|------|-----------|
| 0x00 | 0 | NOP | none | No operation |
| 0x01 | 1 | HALT | none | Retire a child agent or stop main |
| 0x02 | 2 | MOV | pair | `Rd = Rs` |
| 0x03 | 3 | MOVI | reg+imm | `Rd = imm` |
| 0x04 | 4 | LOAD | pair | `Rd = RAM[Rs]` |
| 0x05 | 5 | STORE | pair | `RAM[Rd] = Rs` |
| 0x06 | 6 | LOADI | reg+imm | `Rd = RAM[imm]` |
| 0x07 | 7 | STOREI | reg+imm | `RAM[Rd] = imm` |
| 0x10 | 16 | ADD | pair | `Rd = Rd + Rs` (8-bit wrap) |
| 0x11 | 17 | SUB | pair | `Rd = Rd - Rs` (8-bit wrap) |
| 0x12 | 18 | MUL | pair | `Rd = Rd * Rs` (low 8 bits) |
| 0x13 | 19 | DIV | pair | `Rd = Rd / Rs`; trap 90 if `Rs == 0` |
| 0x14 | 20 | MOD | pair | `Rd = Rd % Rs`; trap 90 if `Rs == 0` |
| 0x15 | 21 | SHL | pair | `Rd = Rd << (Rs mod 8)` |
| 0x16 | 22 | SHR | pair | `Rd = Rd >> (Rs mod 8)` |
| 0x17 | 23 | AND | pair | `Rd = Rd & Rs` |
| 0x18 | 24 | OR | pair | `Rd = Rd \| Rs` |
| 0x19 | 25 | XOR | pair | `Rd = Rd ^ Rs` |
| 0x1A | 26 | NOT | register | `Rd = ~Rd` (8-bit) |
| 0x1B | 27 | NEG | register | `Rd = -Rd` (two's complement, 8-bit) |
| 0x20 | 32 | CMP | pair | Set Z/C/N/P from `Rd - Rs` |
| 0x21 | 33 | TEST | pair | Set Z/P from `Rd & Rs` |
| 0x22 | 34 | CMPI | reg+imm | Set Z/C/N/P from `Rd - imm` |
| 0x30 | 48 | JMP | address | `PC = addr` |
| 0x31 | 49 | JZ | address | Jump if `Z == 1` |
| 0x32 | 50 | JNZ | address | Jump if `Z == 0` |
| 0x33 | 51 | JG | address | Jump if `Z == 0 && N == 0` |
| 0x34 | 52 | JL | address | Jump if `N == 1` |
| 0x35 | 53 | JGE | address | Jump if `N == 0` |
| 0x36 | 54 | JLE | address | Jump if `Z == 1 \|\| N == 1` |
| 0x37 | 55 | CALL | address | Push `PC`, then `PC = addr` |
| 0x38 | 56 | RET | none | `PC = pop()` |
| 0x39 | 57 | JC | address | Jump if `C == 1` |
| 0x3A | 58 | JNC | address | Jump if `C == 0` |
| 0x40 | 64 | PUSH | register | `--SP; RAM[SP] = R` |
| 0x41 | 65 | POP | register | `R = RAM[SP]; SP++` |
| 0x42 | 66 | PUSHI | reg+imm | Push immediate byte; the encoded `Rd` is ignored |
| 0x43 | 67 | PUSHF | none | Push the flags byte |
| 0x50 | 80 | IN | register | Read next input byte; trap 96 when exhausted |
| 0x51 | 81 | OUT | register | Append register byte to output |
| 0x52 | 82 | OUTS | pair+len | Output `len` bytes from `RAM[R[rd]]` |
| 0x53 | 83 | SYS | syscall | Call id 0-7 (see below) |
| 0x60 | 96 | MALLOC | reg+imm | Allocate `imm` bytes; `Rd` is the block start; trap 93 on overrun |
| 0x61 | 97 | FREE | register | Release the live block starting at `R`; trap 93 if `R` is not a live start |
| 0x62 | 98 | COPY | pair+len | Copy `len` bytes from `RAM[R[rs]]` to `RAM[R[rd]]` |
| 0x70 | 112 | SPAWN | packed pair | `Rd = new agent slot`, starting at `PC = R[addr_reg]` |
| 0x71 | 113 | YIELD | none | Switch to the next runnable agent |
| 0x72 | 114 | JOIN | reg+imm | Wait for agent id, or `Rd = target R0` |
| 0x73 | 115 | SEND | packed pair | Send `R[value_reg]` to mailbox `R[id_reg]` |
| 0x74 | 116 | RECV | register | Pop own mailbox into `Rd`; trap 96 if empty |

`SYS` ids: `0` halt, `1` write `R0` as one byte, `2` write
`RAM[R0 .. R0+R1-1]`, `3` write `R0` as unsigned decimal, `4` print remaining
free heap bytes, `5` print live allocated bytes, `6` set `R0` to remaining free
heap bytes, `7` set `R0` to remaining input bytes (8-bit wrap). Other ids trap 94.

## Flags, traps and state

Flags: `Z=1`, `C=2`, `N=4`, `P=8`. `CMP`/`CMPI` compute the 8-bit difference,
set `C` when `Rd < source`, and derive `Z/N/P` from the wrapped result. `TEST`
sets `Z/P` from `Rd & Rs` only. Arithmetic instructions do not update flags.

| Code | Meaning |
|------|---------|
| 90 | Divide or modulo by zero |
| 91 | Stack underflow (`SP == 255` on pop/RET) |
| 92 | Stack overflow (`SP == 0` on push) |
| 93 | Memory bounds: `MALLOC`, invalid `FREE`, `COPY`, `OUTS`, `SYS 2`, mailbox full, jump past program |
| 94 | Bad opcode or unknown SYS id |
| 95 | Bad agent id (`JOIN`/`SEND` target or no free `SPAWN` slot) |
| 96 | Input exhausted or mailbox empty (including `RECV` on main) |
| 97 | Step-limit timeout |

`om_step()` returns `0` while runnable, `1` when halted, and `-code` on a trap.
`om_error_get()` returns the positive code.

## Memory, stack and agents

- **Registers:** `R0-R15`, each an 8-bit value.
- **Program:** separate byte vector indexed by `PC`; jump/addressing operands are
  one byte, so reachable bytecode offsets are 0..255.
- **RAM:** 256 bytes, addresses and values 0..255.
- **Stack:** `SP` starts at 255 and grows down. A push stores at `--SP`; the
  usable stored range is 0..254. Empty is `SP == 255`; overflow is `SP == 0`.
- **Heap:** `MALLOC` first-fits a free block from 224..255, splitting remainders
  and bumping when needed. `FREE` releases a live block start for later reuse.
- **Load/store bounds:** `LOAD` past 255 reads 0 and `STORE` past 255 is
  ignored; `COPY`/`OUTS`/`SYS 2`/`MALLOC` trap 93 on real overruns.
- **I/O:** input and output are separate 4096-byte buffers. `IN` consumes the
  simulated input buffer; `OUT`/`OUTS`/`SYS` append to the output buffer.
- **Agents:** 8 slots; slot 0 is main. `SPAWN` copies the current register file
  into a free child slot and starts it at a register-supplied address. `YIELD`
  performs cooperative round-robin scheduling. `HALT` retires a child; `HALT`
  in main stops the machine. Mailboxes hold 8 bytes per slot, addressable for
  slots 1..7. There are no OS threads and no preemption.

## Assembler syntax

```asm
# comment (also //)
LABEL:
    MOVI R0, 5       # decimal or 0x hex immediate
    MOV  R1, R0
    ADD  R0, R1
    CMPI R0, 8
    JZ   DONE
    OUT  R0
DONE:
    HALT
```

- Mnemonics are case-insensitive; registers are `R0`..`R15`.
- `.dbis` is accepted as a no-op source directive.
- Labels are resolved in two passes and may be used for jump/call addresses and
  immediate operands.
- Pseudo-immediates: `MOV Rd, imm` becomes `MOVI`; `CMP Rd, imm` becomes
  `CMPI`; `ADD/SUB/MUL/DIV/MOD/SHL/SHR/AND/OR/XOR Rd, imm` becomes
  `MOVI R15, imm` followed by the register-register op. `R15` is reserved for
  this expansion.
- Output is raw bytes; there is no container or header.

See `dbis/spec.md` for the full specification and `dbis/examples/` for programs.

## Gates

The gates are the only shell in this repository. Pass the latest driver and a
Diva checkout:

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

- `tests/vm.sh` runs the VM drivers, checks the `bin/*.bin` fixtures and requires
  `VMCORE OK 50/50 OPCODES`.
- `tests/tools.sh` assembles every example, disassembles selected programs, runs
  representative programs, exercises pseudo-immediates and errors, and requires
  50/50 coverage.
- `tests/cli.sh` builds the CLI and exercises help, opcodes, asm, disasm, run,
  debug, repl, error paths and stdin handling.
- `tests/programs.sh` builds `dbis/programs.diva` and verifies all 26 example
  programs against their expected output bytes, requiring `DBIS PROGRAMS OK 26/26`.
- `tests/analysis.sh` builds the profiler, coverage analyzer and linter, and
  checks their reports, negative paths and canonical formatting.
- `tests/debugger_ux.sh` checks listing markers, breakpoint management, watch
  and register-watchpoint stops, step-over CALL, input injection and reset in
  both the debugger and REPL.
- `tests/docs.sh` runs the reference tools and checks that `dbis/spec.md`,
  `README.diva` and the printable spec agree with DBIS v0.4.

If `DIVA_DRIVER` is unset, each gate builds a driver from `DIVA_ROOT` using the
same bootstrap command. CI (`.github/workflows/ci.yml`) checks out
`Team-Deepiri/diva` and runs the same seven gates; add a `DIVA_REPO_TOKEN`
secret when that repository is private.

## Repository layout

```
deepiri-metal-omelette/
├── cli/                 # CLI, shared session code, formatter helpers
├── dbis/
│   ├── isa.diva         # canonical ISA
│   ├── asm_lib.diva     # assembler library
│   ├── disasm_lib.diva  # disassembler library
│   ├── spec.md          # DBIS v0.4 specification
│   ├── opcodes.diva     # reference: real opcode table
│   ├── spec.diva        # reference: runnable spec summary
│   ├── errors.diva      # reference: VM traps 90-97
│   ├── memory.diva      # reference: memory map from VM constants
│   ├── ascii.diva       # reference: printable ASCII 32-126
│   ├── lib.diva         # reference: real helper modules
│   ├── programs.diva    # runnable catalog/verifier for all examples
│   └── examples/        # 26 .dbis programs
├── docs/
│   ├── architecture.md  # data flow and file map
│   └── implementation-plan.md
├── tests/               # vm.sh, tools.sh, cli.sh, programs.sh, analysis.sh, debugger_ux.sh, docs.sh
├── tools/               # assembler, disassembler, debugger, REPL
├── vm/                  # machine, program builders, test drivers, views
├── bin/                 # generated bytecode fixtures
└── README.md, README.diva
```

## Honest limitations

- Values, immediates, addresses and jump targets are 8-bit; RAM is 256 bytes.
- `IN` reads a simulated input buffer, not a live OS stream in the VM API.
- Agents are cooperative and single-process: no OS threads, no preemption, and
  no multicore execution.
- The heap is 32 bytes (224..255) and still shares RAM with the stack; there is
  no collision guard beyond the 0..255 bounds checks.
- The VM interprets DBIS bytecode. It does not execute native hardware
  instructions.
- The assembler emits raw bytes only; there is no object format, linker, debug
  info or source-level mapping.
- `JG`/`JL`/`JGE`/`JLE` still read `Z`/`N`. Use `JC`/`JNC` for unsigned order.
- `SYS 7` writes remaining input into 8-bit `R0`, so counts above 255 wrap.
