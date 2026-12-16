#!/usr/bin/env python3
"""
Add the telescopes in sites.json to tempo, tempo2 and PRESTO.

    add_sites.py tempo2 $TEMPO2            # T2runtime dir: observatories.dat, aliases, clock files
    add_sites.py tempo  <tempo source dir> # obsys.dat (tempo reads it from its source tree)
    add_sites.py presto <presto source dir> $TEMPO2  # barycentering/polyco/SIGPROC-id tables (C + python)
    add_sites.py sigproc|dspsr|xlibs|sigpyproc <source dir> $TEMPO2
                                           # SIGPROC telescope_id -> site name tables
    add_sites.py list   $TEMPO2            # print the resolved site table

Every step is idempotent and fails loudly if a file doesn't look the way it expects,
so an upstream change shows up as a build error rather than a silently skipped site.
Standard library only.
"""

import json
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
MARK = "add_sites.py"


def die(msg):
    sys.exit(f"add_sites.py: ERROR: {msg}")


# ----------------------------------------------------------------------
#  Site table
# ----------------------------------------------------------------------
def read_tempo2_observatories(t2runtime):
    """Return {code_lower: (name, code, (x, y, z))} for uncommented lines; first wins."""
    out = {}
    path = Path(t2runtime) / "observatory" / "observatories.dat"
    for line in path.read_text().splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        tok = s.split()
        if len(tok) < 5:
            continue
        try:
            xyz = tuple(float(v) for v in tok[:3])
        except ValueError:
            continue
        out.setdefault(tok[4].lower(), (tok[3], tok[4], xyz))
    return out


def read_tempo2_aliases(t2runtime):
    """Return {code_lower: [aliases]} from tempo2's aliases file."""
    out = {}
    for line in (Path(t2runtime) / "observatory" / "aliases").read_text().splitlines():
        s = line.split("#", 1)[0].split()
        if s:
            out.setdefault(s[0].lower(), []).extend(a.lower() for a in s[1:])
    return out


def load_sites(t2runtime):
    sites = json.loads((HERE / "sites.json").read_text())["sites"]
    t2 = read_tempo2_observatories(t2runtime) if t2runtime else {}
    for s in sites:
        if "xyz_from_tempo2" in s:
            key = s["xyz_from_tempo2"].lower()
            if key not in t2:
                die(f"{s['label']}: tempo2 code {s['xyz_from_tempo2']} not in observatories.dat")
            s["xyz"] = list(t2[key][2])
            s["tempo2_code"] = t2[key][1]
            s["source"] = f"tempo2 observatories.dat ({t2[key][0]})"
        if not re.fullmatch(r"[A-Z0-9]{2}", s["itoa"]):
            die(f"{s['label']}: itoa code must be 2 upper-case characters")
        if len(s["label"]) > 12:
            die(f"{s['label']}: label longer than tempo's 12-character name field")
    itoas = [s["itoa"] for s in sites]
    if len(set(itoas)) != len(itoas):
        die("duplicate itoa codes in sites.json")
    return sites


# ----------------------------------------------------------------------
#  tempo2
# ----------------------------------------------------------------------
def do_tempo2(t2runtime):
    t2runtime = Path(t2runtime)
    sites = load_sites(t2runtime)
    obs_path = t2runtime / "observatory" / "observatories.dat"
    alias_path = t2runtime / "observatory" / "aliases"
    obs = read_tempo2_observatories(t2runtime)
    aliases = read_tempo2_aliases(t2runtime)
    taken = set(obs) | {v[0].lower() for v in obs.values()} | {a for v in aliases.values() for a in v}

    new_obs, new_alias = [], []
    for s in sites:
        code = s["tempo2_code"]
        mine = [a.lower() for a in [s["itoa"]] + s.get("tempo2_aliases", [])]
        if code.lower() not in obs:
            if s["tempo2_name"].lower() in taken or code.lower() in taken:
                die(f"tempo2 already uses {s['tempo2_name']} or {code} for another site")
            x, y, z = s["xyz"]
            new_obs.append(f" {x:14.3f} {y:14.3f} {z:14.3f}      {s['tempo2_name']:<19} {code}")
        have = set(aliases.get(code.lower(), []))
        todo = [a for a in mine if a not in have]
        for a in todo:
            owner = next((c for c, v in aliases.items() if a in v), None) or (a if a in obs else None)
            if owner and owner != code.lower():
                die(f"tempo2 alias {a} for {s['label']} already belongs to {owner}")
        if todo:
            new_alias.append(f"{code} {' '.join(todo)}")
        if s.get("gps_clock"):
            clk = t2runtime / "clock" / f"{code}2gps.clk"
            if not clk.exists():
                clk.write_text(
                    f"# UTC({code}) UTC(GPS)\n"
                    f"# {s['label']}: GPS-disciplined site clock, assumed zero offset from GPS.\n"
                    f"# Written by {MARK}; replace with measured offsets if they become available.\n"
                    "40000.0 0.0\n70000.0 0.0\n")
                print(f"tempo2: wrote {clk.name}")

    if new_obs:
        with obs_path.open("a") as f:
            f.write(f"\n# Sites added by {MARK} (personal-dockers psrtools image)\n" + "\n".join(new_obs) + "\n")
    if new_alias:
        with alias_path.open("a") as f:
            f.write(f"# Aliases added by {MARK}: 2-letter ITOA codes shared with tempo and PRESTO\n"
                    + "\n".join(new_alias) + "\n")
    print(f"tempo2: {len(new_obs)} observatories, {len(new_alias)} alias lines added")


# ----------------------------------------------------------------------
#  tempo (obsys.dat, fixed format: 3f15.0,2x,i1,2x,a12,8x,a5)
# ----------------------------------------------------------------------
def do_tempo(tempo_src, t2runtime):
    path = Path(tempo_src) / "obsys.dat"
    lines = path.read_text().splitlines()
    existing = {l[70:75].strip()[-2:] for l in lines if len(l) >= 72}
    existing_names = {l[50:62].strip().upper() for l in lines if len(l) >= 62}
    add = []
    for s in load_sites(t2runtime):
        if s["itoa"] in existing:
            if s["label"].upper() in existing_names:
                continue  # already added
            die(f"tempo already uses ITOA code {s['itoa']} for another site")
        x, y, z = s["xyz"]
        line = f"{x:15.3f}{y:15.3f}{z:15.3f}  1  {s['label']:<12}{'':8}-  {s['itoa']}"
        assert line[70:75] == f"-  {s['itoa']}", line
        add.append(line)
    if add:
        path.write_text("\n".join(lines + add) + "\n")
    print(f"tempo: {len(add)} sites added to obsys.dat")


# ----------------------------------------------------------------------
#  PRESTO
# ----------------------------------------------------------------------
def insert_before(text, anchor, block, fname):
    if text.count(anchor) != 1:
        die(f"{fname}: expected exactly one occurrence of anchor {anchor!r}")
    return text.replace(anchor, block + anchor)


def patch(path, anchor, block):
    """Insert block before the single occurrence of anchor (a regex) in path.
    Returns False (and does nothing) if the file was already patched."""
    path = Path(path)
    t = path.read_text()
    if MARK in t:
        return False
    hits = list(re.finditer(anchor, t, re.M))
    if len(hits) != 1:
        die(f"{path}: expected exactly one match for {anchor!r}, found {len(hits)}")
    i = hits[0].start()
    path.write_text(t[:i] + block + t[i:])
    return True


def sigproc_sites(t2runtime):
    sites = [s for s in load_sites(t2runtime) if "sigproc_id" in s]
    ids = [s["sigproc_id"] for s in sites]
    if len(set(ids)) != len(ids):
        die("duplicate sigproc_id in sites.json")
    return sites


def check_free_ids(path, pattern, sites):
    """Fail if any of our SIGPROC ids already appears in path's table (regex group 1 = id)."""
    used = {int(m) for m in re.findall(pattern, Path(path).read_text())}
    clash = [s["label"] for s in sites if s["sigproc_id"] in used]
    if clash:
        die(f"{path}: SIGPROC telescope_id already used for {clash}")


def do_sigproc_ids(kind, src, t2runtime):
    """Map our SIGPROC telescope_ids to site names in the given package."""
    sites = sigproc_sites(t2runtime)
    src = Path(src)
    done = []
    if kind == "presto":
        f = src / "src" / "sigproc_fb.c"
        check_free_ids(f, r"^\s*case (\d+):", sites)
        block = f"    /* {MARK} */\n" + "".join(
            f'    case {s["sigproc_id"]}:\n        strcpy(s->telescope, "{s["label"]}");\n'
            f"        s->beam_FWHM = default_beam;\n        break;\n" for s in sites)
        # the first "default:" in sigproc_fb.c ends get_telescope_name()'s switch
        t = f.read_text()
        if MARK not in t:
            i = t.index('    default:\n        strcpy(s->telescope, "Unknown");')
            f.write_text(t[:i] + block + t[i:]); done.append(f.name)
        f = src / "python" / "presto" / "sigproc.py"
        extra = ", ".join(f'"{s["label"]}": {s["sigproc_id"]}' for s in sites)
        t = f.read_text()
        if MARK not in t:
            old = '"MeerKAT": 64, "KAT-7": 65}'
            if t.count(old) != 1:
                die(f"{f}: telescope_ids table not found")
            t = t.replace(old, f'"MeerKAT": 64, "KAT-7": 65,\n                 # {MARK}\n                 {extra}}}')
            f.write_text(t); done.append(f.name)
    elif kind == "sigproc":
        f = src / "src" / "aliases.c"
        block = f"  /* {MARK} */\n" + "".join(
            f'  case {s["sigproc_id"]}:\n    strcpy(string,"{s["label"]}");\n    break;\n' for s in sites)
        if patch(f, r'^  default: *\n    strcpy\(string,"\?\?\?\?\?\?\?"\);', block): done.append(f.name)
    elif kind == "dspsr":
        f = src / "Kernel" / "Formats" / "sigproc" / "SigProcObservation.C"
        t = f.read_text()
        if MARK not in t:
            names = f"    // {MARK}\n" + "".join(
                f'    case {s["sigproc_id"]}:\n      return "{s["label"]}";\n' for s in sites)
            ids = f"    // {MARK}\n" + "".join(
                f'    else if (itoa == "{s["itoa"]}") return {s["sigproc_id"]};\n' for s in sites)
            t = insert_before(t, '    case 64:\n      return "MeerKAT";', names, f)
            t = insert_before(t, '    else if (itoa == "MK") return 64;', ids, f)
            f.write_text(t); done.append(f.name)
    elif kind == "xlibs":
        f = src / "src" / "formats" / "filterbank.cpp"
        t = f.read_text()
        if MARK not in t:
            names = f"\t// {MARK}\n" + "".join(
                f'\tcase {s["sigproc_id"]}:\n\t\ts_telescope = "{s["label"]}";\n\t\tbreak;\n' for s in sites)
            ids = f"\t// {MARK}\n" + "".join(
                f'\telse if (iequals(s_telescope, "{s["label"]}"))\n\t{{\n\t\treturn {s["sigproc_id"]};\n\t}}\n'
                for s in sites)
            t = insert_before(t, '\tcase 64:\n\t\ts_telescope = "MeerKAT";', names, f)
            t = insert_before(t, '\telse if (iequals(s_telescope, "MeerKAT"))', ids, f)
            f.write_text(t); done.append(f.name)
    elif kind == "sigpyproc":
        f = src / "src" / "sigpyproc" / "io" / "sigproc.py"
        block = f"        # {MARK}\n" + "".join(f'        "{s["label"]}": {s["sigproc_id"]},\n' for s in sites)
        if patch(f, r'^        "MeerKAT": 64,\n', block): done.append(f.name)
    else:
        die(f"unknown package {kind}")
    ids = ", ".join(f"{s['label']}={s['sigproc_id']}" for s in sites)
    print(f"{kind}: SIGPROC telescope_ids {ids} -> {', '.join(done) or 'already patched'}")


def do_presto(presto_src, t2runtime):
    src = Path(presto_src)
    sites = load_sites(t2runtime)
    do_sigproc_ids("presto", src, t2runtime)
    if MARK in (src / "src" / "observatories.c").read_text():
        print("presto: site tables already patched")
        return

    # 1. src/observatories.c: ITOA code -> ITRF xyz used by barycenter()
    f = src / "src" / "observatories.c"
    t = f.read_text()
    if MARK not in t:
        m = re.search(r"static observatory obss\[\] = \{.*?\n(\};)", t, re.S)
        if not m:
            die(f"{f}: obss[] table not found")
        existing = set(re.findall(r'\{"([A-Z0-9 ]{2})",', t[: m.end()]))
        for s in sites:
            if s["itoa"] in existing:
                die(f"{f}: PRESTO already uses code {s['itoa']}")
        rows = f"    /* {MARK} */\n" + "".join(
            f'    {{"{s["itoa"]}", "{s["label"]}", {s["xyz"][0]:.3f}, {s["xyz"][1]:.3f}, {s["xyz"][2]:.3f}}},\n'
            for s in sites)
        t = t[: m.start(1)] + rows + t[m.start(1):]
        f.write_text(t)

    # 2. src/misc_utils.c: header telescope name -> ITOA code + familiar name
    f = src / "src" / "misc_utils.c"
    t = f.read_text()
    if MARK not in t:
        block = f"    /* {MARK} */\n"
        for s in sites:
            cond = " ||\n               ".join(f'(strcmp(scope, "{n}") == 0)' for n in s["presto_names"])
            block += (f"    }} else if ({cond}) {{\n"
                      f'        strcpy(obscode, "{s["itoa"]}");\n'
                      f'        strcpy(outname, "{s["label"]}");\n')
        t = insert_before(t, '    } else if (strcmp(scope, "geocenter") == 0) {', block, f)
        f.write_text(t)

    # 3. src/polycos.c: familiar name -> tempo2 site for prepfold's polycos.
    #    tempo2 prints the site with %5s, so use the 2-letter alias add_sites adds to tempo2.
    f = src / "src" / "polycos.c"
    t = f.read_text()
    if MARK not in t:
        rows = f"    /* {MARK}: tempo2 aliases; no TEMPO one-char code ('-') */\n" + "".join(
            f'    {{"{s["label"]}", "{s["itoa"]}", \'-\', 12}},\n' for s in sites)
        t = insert_before(t, '    {"Geocenter", "coe", \'0\', 12},', rows, f)
        f.write_text(t)

    # 4. python/presto/observatories.py: python mirror of telescope_to_tempocode()
    f = src / "python" / "presto" / "observatories.py"
    t = f.read_text()
    if MARK not in t:
        rows = f"    # {MARK}\n" + "".join(
            f'    "{n}": ("{s["itoa"]}", "{s["label"]}"),\n' for s in sites for n in s["presto_names"])
        t = insert_before(t, '    "geocenter":  ("0 ", "Geocenter"),', rows, f)
        f.write_text(t)

    print(f"presto: {len(sites)} sites added to observatories.c, misc_utils.c, polycos.c, observatories.py")


def do_list(t2runtime):
    print(f"{'label':10} {'itoa':4} {'tempo2':8} {'x':>15} {'y':>15} {'z':>15}  source")
    for s in load_sites(t2runtime):
        x, y, z = s["xyz"]
        print(f"{s['label']:10} {s['itoa']:4} {s['tempo2_code']:8} {x:15.3f} {y:15.3f} {z:15.3f}  {s['source']}")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    cmd, target = sys.argv[1], sys.argv[2]
    t2 = sys.argv[3] if len(sys.argv) > 3 else None
    if cmd == "tempo2":
        do_tempo2(target)
    elif cmd == "tempo":
        do_tempo(target, t2 or die("tempo needs the T2runtime dir as a 3rd argument (for LOFAR positions)"))
    elif cmd == "presto":
        do_presto(target, t2 or die("presto needs the T2runtime dir as a 3rd argument (for LOFAR positions)"))
    elif cmd in ("sigproc", "dspsr", "xlibs", "sigpyproc"):
        do_sigproc_ids(cmd, target, t2 or die(f"{cmd} needs the T2runtime dir as a 3rd argument"))
    elif cmd == "list":
        do_list(target)
    else:
        sys.exit(__doc__)
