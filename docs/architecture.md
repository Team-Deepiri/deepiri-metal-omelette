# Architecture

`deepiri-metal-omelette` is a small, self-contained DBIS v0.4 toolchain and
virtual machine. Everything executable is pure Diva; shell appears only in the
test gates and CI.

## Data flow

```
                       dbis/examples/*.dbis
                               |
                               v
  dbis/asm_lib.diva  --->  two-pass assembler  --->  byte vector
        ^                        |                       |
        |                        |                       v
  dbis/isa.diva  <-------+       |               vm/machine.diva
        ^                |       |               (load / step / run)
        |                |       |                       |
  vm/progs.diva ---------+       |                       v
                                 |          R0-R15, PC, SP, FLAGS
  cli/omelette.diva  ------------+          RAM, stack, heap, agents
  tools/assembler.diva                                     |
                                                           v
  dbis/disasm_lib.diva  <---  tools/disassembler.diva   output buffer
  tools/debugger.diva   <---  vm/machine.diva           tools/repl.diva
```

1. An assembler caller (`tools/assembler.diva`, `cli/omelette.diva asm/run`,
   or `vm/progs.diva`) asks `dbis/isa.diva` for opcode values, operand counts
   and encoding byte counts.
2. `dbis/asm_lib.diva` resolves labels in two passes and emits one byte vector.
   Pseudo-immediates expand to `MOVI R15, imm` plus a register-register op.
3. `vm/machine.diva` loads that vector into a separate program buffer and
   interprets it. `PC` indexes the program buffer; the 256-byte RAM is only
   reachable through `LOAD`/`STORE`/`COPY`/`OUTS` and the stack.
4. Output accumulates in a 4096-byte buffer and is printed by the caller or
   returned to the CLI. `dbis/disasm_lib.diva` decodes the same bytes back to
   text using the same ISA tables.

No component re-implements opcode values. `vm/progs.diva`, the assembler, the
disassembler, `dbis/opcodes.diva` and `dbis/spec.diva` all derive from
`dbis/isa.diva`; the VM's constants and trap codes live in `vm/machine.diva` and
are imported by `dbis/memory.diva`.

## VM state

Each agent slot has its own 16-register file, `PC`, `FLAGS` and runnable flag.
The machine owns global state shared by all agents:

| State | Owner | Notes |
|-------|-------|-------|
| Program vector | `om_prog` (int vector) | Separate from RAM; length via `int_vec_len`; one-byte addresses |
| Registers and flags | `om_regs`, `om_flags`, `om_pc` | Current agent's live register file |
| RAM | `om_ram` | 256 bytes; stack and heap share it |
| Stack pointer | `om_sp` | Global; starts at 255, grows down |
| Heap | first-fit tables, `om_heap_top` | Global; starts at 224; FREE reuses and coalesces |
| Input buffer | `om_input`, `om_input_len`, `om_input_pos` | Simulated, 4096 bytes |
| Output buffer | `om_output`, `om_output_count` | 4096 bytes |
| Mailboxes | `om_mailbox`, `om_mailbox_len` | 8 slots x 8 bytes; slots 1-7 usable |
| Agent slots | `om_agent_regs`, `om_agent_pc`, `om_agent_flags`, `om_agent_runnable` | 8 slots; slot 0 main |
| Step counter | `om_steps` | Checked by `om_run` |
| Current agent | `om_current_agent` | Scheduler cursor |
| Error | `om_error` | 0 or trap 90-97 |
| Halted | `om_halted` | Main halt flag |

Because the stack and heap share RAM, a program must keep stack depth and heap
use disjoint. The only guard is the 0..255 bounds check on each operation.

## Execution lifecycle

1. `om_reset()` allocates the state arrays, clears registers, RAM, buffers,
   output/input lengths and agent slots, sets `PC = 0`, `SP = 255`, flags 0,
   heap top 224, current agent 0, main runnable, error 0, halted 0.
2. `om_load(prog)` copies the incoming int vector into `om_prog`, coercing each
   byte with `om_u8()`, and resets `PC` to 0.
3. `om_step()`:
   - returns 1 if halted, 0 if it executed one instruction, `-code` on a trap;
   - fetches and validates the opcode, advances `PC` by one;
   - consumes the operand bytes declared by `isa_encoding_bytes()`;
   - executes the instruction;
   - validates branch/call targets against the program length;
   - for control-flow changes, writes `PC` directly.
4. `om_run(limit)` loops `om_step()` until halt, trap or the step limit. A limit
   of 0 means `OM_DEFAULT_LIMIT` (100000); exceeding it traps 97.
5. The CLI/debugger/REPL reads registers and RAM through the exported getters
   and prints output through the shared formatter.

## Scheduling

- Slot 0 (main) is runnable after reset.
- `SPAWN` copies the current register file and flags into the first free child
  slot and starts it at a register-supplied PC.
- `YIELD` saves the current slot and switches to the next runnable slot in
  round-robin order; if no other slot is runnable it continues the current one.
- `HALT` retires a child and switches; `HALT` in main stops the machine.
- `JOIN` re-executes itself (by rewinding its own bytes) while the target is
  runnable, then writes the target's `R0` into the destination register.
- `SEND`/`RECV` use per-slot 8-byte mailboxes. `SEND` to a full mailbox traps
  93; `RECV` from an empty mailbox or main traps 96.

Scheduling is cooperative: an agent runs until it yields, halts, joins, sends,
receives or traps. There is no timer, preemption or OS thread.

## Tool layers

| Layer | Responsibility |
|-------|----------------|
| `dbis/isa.diva` | Single source of truth for opcode values, names, operand shapes |
| `dbis/asm_lib.diva` | Tokenize, parse, two-pass labels, pseudo-imm expansion, error reporting |
| `dbis/disasm_lib.diva` | Decode bytes, format addresses/registers/immediates, stop at truncation |
| `vm/progs.diva` | Encode VM test programs without hand-written byte arrays |
| `vm/machine.diva` | State, opcode semantics, traps, scheduler, load/step/run API |
| `vm/{omelette,tests,test_suite,benchmarks}.diva` | Gate drivers for coverage, behavior, traps and benchmarks |
| `vm/{boot,registers,state,emulator}.diva` | Human-readable assertions and views over the real VM |
| `tools/assembler.diva` | File-to-file assembler wrapper |
| `tools/disassembler.diva` | File-to-listing disassembler wrapper |
| `cli/session.diva`, `cli/omelette_lib.diva` | Shared load/assemble/execute/format for CLI, debugger and REPL |
| `cli/omelette.diva` | Subcommand dispatch: run, asm, disasm, debug, repl, opcodes |
| `tools/debugger_lib.diva`, `tools/debugger.diva` | Breakpoints, stepping, inspections, watch, backtrace, state |
| `tools/repl_lib.diva`, `tools/repl.diva` | Interactive session loop and dot-commands |
| `dbis/*.diva` reference tools | Print ISA, spec, errors, memory map, ASCII, module list |

## Invariants

- Opcode bytes are unique and match `dbis/isa.diva`.
- `isa_operand_bytes()` is the count printed by tools; `isa_encoding_bytes()` is
  the count consumed by the VM.
- Registers are 8-bit; writes wrap modulo 256; reads of invalid register numbers
  return 0.
- `SP` starts at 255. Push stores at `--SP`; pop reads at `SP` then increments.
- BRANCH targets are one byte and must be less than the program length.
- `HALT` stops main explicitly; running off the end of the program also halts
  cleanly. Traps return negative codes.
- Agents share RAM, input, output and program; they have separate PC, flags and
  registers.
- Main (slot 0) cannot be the target of `SEND` or `RECV`.

## Testing

```
tests/vm.sh      -> vm/omelette.diva, vm/tests.diva, vm/test_suite.diva,
                    vm/benchmarks.diva, bin/*.bin fixtures, 50/50 opcodes
tests/tools.sh   -> assemble all examples, disassemble/run representative ones,
                    pseudo-immediates, error paths, 50/50 coverage
tests/cli.sh     -> build CLI, help, opcodes, asm, disasm, run, debug, repl,
                    error paths, stdin
tests/programs.sh -> assemble and run all 26 example programs
tests/analysis.sh -> profiler, coverage, lint
tests/debugger_ux.sh -> debugger/REPL listing, watches, input, reset
tests/docs.sh    -> reference tools, README.diva, spec.md v0.4 markers
```

`tests/*.sh` locate a driver via `DIVA_DRIVER` or build one from `DIVA_ROOT`.
CI performs the same steps against `Team-Deepiri/diva` on `main`.
