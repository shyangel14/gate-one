//! Cross-reference finder for an x64 PE (the game exe), for the co-op mod's
//! reverse engineering. Reads the file locally and prints RVAs plus a few
//! instructions of context; it never writes or copies the image anywhere.
//!
//! ```text
//! xref <exe> <mode> <addr> [--len N] [--ctx N] [--max N]
//!   modes:  --writes  memory writes (RIP-relative) into [addr, addr+len)
//!           --reads   memory reads  (RIP-relative) from [addr, addr+len)
//!           --refs    any RIP-relative operand or LEA in [addr, addr+len)
//!           --calls   direct CALL/JMP to addr
//!           --func    disassemble the function containing addr (from .pdata)
//!   addr:   VA at the preferred base (0x14xxxxxxx) or an RVA, hex
//!   --len   bytes covered from addr (default 8)
//!   --ctx   instructions of context before and after (default 3)
//!   --max   stop after N hits (default 200)
//! ```

use std::collections::VecDeque;
use std::process::ExitCode;

use iced_x86::{
    Decoder, DecoderOptions, FlowControl, Formatter, Instruction, InstructionInfoFactory,
    IntelFormatter, OpAccess, Register,
};
use object::read::pe::{ImageNtHeaders, PeFile64};
use object::{LittleEndian as LE, Object, ObjectSection, SectionFlags};

#[derive(Clone, Copy, PartialEq, Eq)]
enum Mode {
    Writes,
    Reads,
    Refs,
    Calls,
    Func,
}

struct Args {
    exe: String,
    mode: Mode,
    addr: u64,
    len: u64,
    ctx: usize,
    max: usize,
}

fn parse_hex(s: &str) -> Result<u64, String> {
    let t = s.trim().trim_start_matches("0x").replace('_', "");
    u64::from_str_radix(&t, 16).map_err(|e| format!("bad hex `{s}`: {e}"))
}

fn parse_args() -> Result<Args, String> {
    let mut it = std::env::args().skip(1);
    let exe = it.next().ok_or("missing <exe>")?;
    let mut mode = None;
    let mut addr = None;
    let (mut len, mut ctx, mut max) = (8u64, 3usize, 200usize);
    while let Some(a) = it.next() {
        let mut val = || it.next().ok_or(format!("{a} needs a value"));
        match a.as_str() {
            "--writes" => (mode, addr) = (Some(Mode::Writes), Some(parse_hex(&val()?)?)),
            "--reads" => (mode, addr) = (Some(Mode::Reads), Some(parse_hex(&val()?)?)),
            "--refs" => (mode, addr) = (Some(Mode::Refs), Some(parse_hex(&val()?)?)),
            "--calls" => (mode, addr) = (Some(Mode::Calls), Some(parse_hex(&val()?)?)),
            "--func" => (mode, addr) = (Some(Mode::Func), Some(parse_hex(&val()?)?)),
            "--len" => {
                let v = val()?;
                len = if v.starts_with("0x") { parse_hex(&v)? } else { v.parse().map_err(|e| format!("--len: {e}"))? };
            }
            "--ctx" => ctx = val()?.parse().map_err(|e| format!("--ctx: {e}"))?,
            "--max" => max = val()?.parse().map_err(|e| format!("--max: {e}"))?,
            _ => return Err(format!("unknown argument `{a}`")),
        }
    }
    Ok(Args {
        exe,
        mode: mode.ok_or("give one of --writes/--reads/--refs/--calls/--func")?,
        addr: addr.unwrap(),
        len: len.max(1),
        ctx,
        max,
    })
}

struct Code<'a> {
    va: u64,
    bytes: &'a [u8],
}

struct Image<'a> {
    base: u64,
    code: Vec<Code<'a>>,
    /// `.pdata` (begin RVA, end RVA), sorted.
    funcs: Vec<(u32, u32)>,
}

fn load(data: &[u8]) -> Result<Image<'_>, String> {
    let pe = PeFile64::parse(data).map_err(|e| format!("not a PE64: {e}"))?;
    let base = pe.relative_address_base();
    let mut code = Vec::new();
    for s in pe.sections() {
        let SectionFlags::Coff { characteristics } = s.flags() else { continue };
        // IMAGE_SCN_MEM_EXECUTE
        if characteristics.0 & 0x2000_0000 == 0 {
            continue;
        }
        let bytes = s.data().map_err(|e| format!("section data: {e}"))?;
        code.push(Code { va: s.address(), bytes });
    }
    let mut funcs = Vec::new();
    let dirs = pe.data_directories();
    // IMAGE_DIRECTORY_ENTRY_EXCEPTION
    if let Some(dir) = dirs.get(3) {
        let (rva, size) = (dir.virtual_address.get(LE), dir.size.get(LE));
        if rva != 0 && size != 0 {
            let sections = pe.section_table();
            if let Some(raw) = sections.pe_data_at(data, rva) {
                let raw = &raw[..(size as usize).min(raw.len())];
                for e in raw.chunks_exact(12) {
                    let b = u32::from_le_bytes(e[0..4].try_into().unwrap());
                    let en = u32::from_le_bytes(e[4..8].try_into().unwrap());
                    if b != 0 && en > b {
                        funcs.push((b, en));
                    }
                }
            }
        }
    }
    funcs.sort_unstable();
    let _ = pe.nt_headers().optional_header();
    Ok(Image { base, code, funcs })
}

impl Image<'_> {
    fn func_of(&self, rva: u32) -> Option<(u32, u32)> {
        let i = self.funcs.partition_point(|&(b, _)| b <= rva);
        let f = *self.funcs.get(i.checked_sub(1)?)?;
        (rva < f.1).then_some(f)
    }
}

fn fmt(f: &mut IntelFormatter, ins: &Instruction, base: u64) -> String {
    let mut s = String::new();
    f.format(ins, &mut s);
    format!("  {:#010x}  {s}", ins.ip() - base)
}

fn hit(mode: Mode, ins: &Instruction, info: &mut InstructionInfoFactory, lo: u64, hi: u64) -> bool {
    match mode {
        Mode::Calls => {
            matches!(ins.flow_control(), FlowControl::Call | FlowControl::UnconditionalBranch | FlowControl::ConditionalBranch)
                && ins.near_branch_target() == lo
        }
        Mode::Refs => {
            ins.is_ip_rel_memory_operand() && (lo..hi).contains(&ins.ip_rel_memory_address())
        }
        Mode::Writes | Mode::Reads => {
            if !ins.is_ip_rel_memory_operand() {
                return false;
            }
            let target = ins.ip_rel_memory_address();
            if !(lo..hi).contains(&target) {
                return false;
            }
            // iced resolves RIP-relative operands: base `None` (or `RIP`) and the
            // displacement holding the absolute target.
            info.info(ins).used_memory().iter().any(|m| {
                matches!(m.base(), Register::RIP | Register::None)
                    && m.index() == Register::None
                    && (lo..hi).contains(&m.displacement())
                    && match (mode, m.access()) {
                        (Mode::Writes, OpAccess::Write | OpAccess::CondWrite | OpAccess::ReadWrite | OpAccess::ReadCondWrite) => true,
                        (Mode::Reads, OpAccess::Read | OpAccess::CondRead | OpAccess::ReadWrite | OpAccess::ReadCondWrite) => true,
                        _ => false,
                    }
            })
        }
        Mode::Func => false,
    }
}

fn run(a: &Args) -> Result<(), String> {
    let data = std::fs::read(&a.exe).map_err(|e| format!("read {}: {e}", a.exe))?;
    let img = load(&data)?;
    let va = if a.addr < img.base { img.base + a.addr } else { a.addr };
    let mut f = IntelFormatter::new();
    f.options_mut().set_rip_relative_addresses(true);
    f.options_mut().set_first_operand_char_index(10);
    println!(
        "image base {:#x}, {} code section(s), {} .pdata functions, target VA {:#x} (RVA {:#x})",
        img.base,
        img.code.len(),
        img.funcs.len(),
        va,
        va - img.base
    );

    if a.mode == Mode::Func {
        let rva = (va - img.base) as u32;
        let (b, e) = img.func_of(rva).ok_or("no .pdata function contains that address")?;
        println!("function {:#x}..{:#x} ({} bytes)", b, e, e - b);
        let start = img.base + u64::from(b);
        let sec = img
            .code
            .iter()
            .find(|c| (c.va..c.va + c.bytes.len() as u64).contains(&start))
            .ok_or("function not in a code section")?;
        let off = (start - sec.va) as usize;
        let end = (img.base + u64::from(e) - sec.va) as usize;
        let mut d = Decoder::with_ip(64, &sec.bytes[off..end.min(sec.bytes.len())], start, DecoderOptions::NONE);
        for ins in &mut d {
            println!("{}", fmt(&mut f, &ins, img.base));
        }
        return Ok(());
    }

    let (lo, hi) = (va, va + a.len);
    let mut info = InstructionInfoFactory::new();
    let mut hits = 0usize;
    for sec in &img.code {
        let mut d = Decoder::with_ip(64, sec.bytes, sec.va, DecoderOptions::NONE);
        let mut prev: VecDeque<Instruction> = VecDeque::with_capacity(a.ctx + 1);
        let mut after = 0usize;
        let mut ins = Instruction::default();
        while d.can_decode() {
            d.decode_out(&mut ins);
            if after > 0 {
                println!("{}", fmt(&mut f, &ins, img.base));
                after -= 1;
                if after == 0 {
                    println!();
                }
            }
            if !ins.is_invalid() && hit(a.mode, &ins, &mut info, lo, hi) {
                hits += 1;
                let rva = (ins.ip() - img.base) as u32;
                match img.func_of(rva) {
                    Some((b, _)) => println!("hit {hits}: RVA {rva:#x} in func {b:#x} (+{:#x})", rva - b),
                    None => println!("hit {hits}: RVA {rva:#x} (no .pdata function)"),
                }
                for p in &prev {
                    println!("{}", fmt(&mut f, p, img.base));
                }
                println!("{}   <==", fmt(&mut f, &ins, img.base));
                after = a.ctx;
                if a.ctx == 0 {
                    println!();
                }
                if hits >= a.max {
                    println!("(stopped at --max {})", a.max);
                    return Ok(());
                }
            }
            if a.ctx > 0 {
                if prev.len() == a.ctx {
                    prev.pop_front();
                }
                prev.push_back(ins);
            }
        }
    }
    println!("{hits} hit(s)");
    Ok(())
}

fn main() -> ExitCode {
    let args = match parse_args() {
        Ok(a) => a,
        Err(e) => {
            eprintln!("xref: {e}\nsee the header of src/main.rs for usage");
            return ExitCode::from(2);
        }
    };
    match run(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(e) => {
            eprintln!("xref: {e}");
            ExitCode::FAILURE
        }
    }
}
