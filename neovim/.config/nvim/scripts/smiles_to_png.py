#!/usr/bin/env python3
import argparse
import json
import math
import os
import sys

SUCCESS = 0
NO_INPUT = 1
BAD_REQUEST = 2
INVALID_SMILES = 3
MISSING_RDKIT = 4

try:
    from rdkit import Chem
    from rdkit.Chem import rdDepictor
    from rdkit.Chem.Draw import rdMolDraw2D

    HAS_RDKIT = True
except ImportError:
    HAS_RDKIT = False

ELEMENT_KEYS = {
    7: "N",
    8: "O",
    9: "F",
    15: "P",
    16: "S",
    17: "Cl",
    35: "Br",
    53: "I",
}

# Defaults & layout tuning
DEFAULT_CELL_W = 18.0
DEFAULT_CELL_H = 42.0
DEFAULT_BOND_ROWS = 2.0
RDKIT_BOND_LEN = 1.5
MIN_PX_PER_COL = 18.0
BOND_LINE_WIDTH = 2.0

DEFAULT_MIN_COLS = 4
DEFAULT_MIN_ROWS = 2
DEFAULT_MAX_COLS = 80
DEFAULT_MAX_ROWS = 28
MAX_GRID_COLS = 4

DEFAULT_COORD_PAD = 1.0
MIN_SPAN_X = 1.6
MIN_SPAN_Y = 1.2
DRAW_PADDING = 0.03
MAX_CANVAS_W = 1800
MAX_CANVAS_H = 1400


def positive_float(raw: str) -> float:
    try:
        value = float(raw)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid float value: {raw!r}") from exc
    if not math.isfinite(value) or value <= 0:
        raise argparse.ArgumentTypeError("must be a positive finite number")
    return value


def non_negative_float(raw: str) -> float:
    try:
        value = float(raw)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid float value: {raw!r}") from exc
    if not math.isfinite(value) or value < 0:
        raise argparse.ArgumentTypeError("must be a non-negative finite number")
    return value


def positive_int(raw: str) -> int:
    try:
        value = int(raw)
    except ValueError as exc:
        raise argparse.ArgumentTypeError(f"invalid int value: {raw!r}") from exc
    if value < 1:
        raise argparse.ArgumentTypeError("must be >= 1")
    return value


def compact_float(val: float) -> float:
    return float(f"{val:.6g}")


def hex_to_rgb(value: str) -> tuple[float, float, float]:
    if isinstance(value, str):
        s = value.lstrip("#")
        if len(s) == 6:
            try:
                return (
                    int(s[0:2], 16) / 255.0,
                    int(s[2:4], 16) / 255.0,
                    int(s[4:6], 16) / 255.0,
                )
            except ValueError:
                pass
    raise ValueError(f"Invalid hex color: {value!r}")


def apply_theme(opts, theme_json: str | None) -> None:
    opts.setBackgroundColour((0.0, 0.0, 0.0, 0.0))
    if not theme_json:
        return

    try:
        theme = json.loads(theme_json)
    except json.JSONDecodeError as exc:
        raise ValueError(f"invalid JSON: {exc.msg}") from exc
    if not isinstance(theme, dict):
        raise ValueError("theme must be a JSON object")

    palette = {}
    fg = theme.get("fg")
    if fg:
        fg_rgb = hex_to_rgb(fg)
        opts.setSymbolColour(fg_rgb)
        palette.update({-1: fg_rgb, 0: fg_rgb, 1: fg_rgb, 6: fg_rgb})

    for atomic_num, key in ELEMENT_KEYS.items():
        color = theme.get(key)
        if color:
            palette[atomic_num] = hex_to_rgb(color)

    if palette:
        opts.updateAtomPalette(palette)


def detect_cell_size() -> tuple[float, float] | None:
    try:
        import fcntl
        import struct
        import termios
    except ImportError:
        return None

    fd = None
    try:
        fd = os.open("/dev/tty", os.O_RDONLY | os.O_NOCTTY)
        packed = fcntl.ioctl(
            fd, termios.TIOCGWINSZ, struct.pack("HHHH", 0, 0, 0, 0)
        )
        rows, cols, xpx, ypx = struct.unpack("HHHH", packed)
        if rows > 0 and cols > 0 and xpx >= cols * 2 and ypx >= rows * 2:
            return (xpx / cols, ypx / rows)
    except OSError:
        return None
    finally:
        if fd is not None:
            os.close(fd)
    return None


def resolve_cell_size(
    cell_width: float | None, cell_height: float | None
) -> tuple[float, float, str]:
    if cell_width is not None and cell_height is not None:
        return (cell_width, cell_height, "config")
    detected = detect_cell_size()
    if detected is not None:
        return (detected[0], detected[1], "tty")
    return (DEFAULT_CELL_W, DEFAULT_CELL_H, "fallback")


def molecule_span(mol, pad: float) -> tuple[float, float]:
    if mol.GetNumAtoms() <= 1:
        return (max(MIN_SPAN_X, pad), max(MIN_SPAN_Y, pad))
    conf = mol.GetConformer()
    xs = [conf.GetAtomPosition(i).x for i in range(mol.GetNumAtoms())]
    ys = [conf.GetAtomPosition(i).y for i in range(mol.GetNumAtoms())]
    span_x = max(MIN_SPAN_X, (max(xs) - min(xs)) + pad)
    span_y = max(MIN_SPAN_Y, (max(ys) - min(ys)) + pad)
    return (span_x, span_y)


def choose_cell_grid(
    total_sx: float,
    total_sy: float,
    cell_w: float,
    cell_h: float,
    bond_rows: float,
    min_cols: int,
    min_rows: int,
    max_cols: int,
    max_rows: int,
) -> tuple[int, int, float]:
    lo_c = min(min_cols, max_cols)
    lo_r = min(min_rows, max_rows)
    cell_aspect = cell_h / cell_w
    rows_per_unit = bond_rows / RDKIT_BOND_LEN

    ideal_rows = total_sy * rows_per_unit
    ideal_cols = total_sx * rows_per_unit * cell_aspect

    fit_scale = min(1.0, max_cols / ideal_cols, max_rows / ideal_rows)
    scaled_cols = ideal_cols * fit_scale
    scaled_rows = ideal_rows * fit_scale

    # Using ceil independently avoids inflating cols when min_rows clamps flat molecules (e.g. CC).
    cols = max(lo_c, min(max_cols, math.ceil(scaled_cols - 1e-9)))
    rows = max(lo_r, min(max_rows, math.ceil(scaled_rows - 1e-9)))
    return (cols, rows, fit_scale)


def panel_pixels(
    cell_cols: int,
    cell_rows: int,
    grid_cols: int,
    grid_rows: int,
    cell_w: float,
    cell_h: float,
    scale: float | None,
) -> tuple[int, int]:
    eff_scale = (
        scale
        if scale is not None
        else float(max(1, math.ceil(MIN_PX_PER_COL / cell_w)))
    )
    raw_w = cell_cols * cell_w * eff_scale
    raw_h = cell_rows * cell_h * eff_scale
    px_scale = min(1.0, MAX_CANVAS_W / raw_w, MAX_CANVAS_H / raw_h)
    if px_scale < 1.0:
        return (
            max(1, math.floor((raw_w * px_scale) / grid_cols)),
            max(1, math.floor((raw_h * px_scale) / grid_rows)),
        )
    return (
        max(1, round(raw_w / grid_cols)),
        max(1, round(raw_h / grid_rows)),
    )


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Render SMILES to cell-fitted PNG using RDKit."
    )
    parser.add_argument("output", nargs="?", default=None, help="Output PNG path")
    parser.add_argument(
        "--probe",
        action="store_true",
        help="Print JSON with resolved cell size, source, and RDKit availability, then exit",
    )
    parser.add_argument("--theme", default=None, help="JSON string of atom colors")
    parser.add_argument(
        "--cell-width",
        type=positive_float,
        default=None,
        help="Terminal cell width in pixels; pairs with --cell-height",
    )
    parser.add_argument(
        "--cell-height",
        type=positive_float,
        default=None,
        help="Terminal cell height in pixels; pairs with --cell-width",
    )
    parser.add_argument(
        "--bond-rows",
        type=positive_float,
        default=DEFAULT_BOND_ROWS,
        help="Target height of one standard C-C bond in terminal rows",
    )
    parser.add_argument(
        "--scale",
        type=positive_float,
        default=None,
        help="Pixel supersampling multiplier per terminal cell (auto when omitted)",
    )
    parser.add_argument(
        "--pad",
        type=non_negative_float,
        default=DEFAULT_COORD_PAD,
        help="Total RDKit coordinate padding added to molecule span (default: 1.0)",
    )
    parser.add_argument(
        "--min-cols",
        type=positive_int,
        default=DEFAULT_MIN_COLS,
        help="Minimum image width in terminal columns",
    )
    parser.add_argument(
        "--min-rows",
        type=positive_int,
        default=DEFAULT_MIN_ROWS,
        help="Minimum image height in terminal rows",
    )
    parser.add_argument(
        "--max-cols",
        type=positive_int,
        default=DEFAULT_MAX_COLS,
        help="Maximum image width in terminal columns",
    )
    parser.add_argument(
        "--max-rows",
        type=positive_int,
        default=DEFAULT_MAX_ROWS,
        help="Maximum image height in terminal rows",
    )
    args = parser.parse_args()
    if (args.cell_width is None) != (args.cell_height is None):
        parser.error("--cell-width and --cell-height must be provided together")
    if not args.probe and not args.output:
        parser.error("output path is required unless --probe is set")
    return args


def emit_json(payload: dict) -> None:
    sys.stdout.write(json.dumps(payload, separators=(",", ":")) + "\n")


def main() -> int:
    args = parse_args()
    cell_w, cell_h, cell_source = resolve_cell_size(args.cell_width, args.cell_height)

    if args.probe:
        emit_json(
            {
                "cell_w": compact_float(cell_w),
                "cell_h": compact_float(cell_h),
                "cell_source": cell_source,
                "rdkit": HAS_RDKIT,
            }
        )
        return SUCCESS

    if not HAS_RDKIT:
        sys.stderr.write("RDKit is not installed for this Python interpreter.\n")
        return MISSING_RDKIT

    smiles_list = []
    for raw_line in sys.stdin.read().splitlines():
        line = raw_line.strip()
        if line and not line.startswith(("#", "//")):
            smiles_list.append(line)

    if not smiles_list:
        sys.stderr.write("No SMILES string provided.\n")
        return NO_INPUT

    smiles_params = Chem.SmilesParserParams()
    smiles_params.removeHs = False
    mols = []
    for smi in smiles_list:
        mol = Chem.MolFromSmiles(smi, smiles_params)
        if mol is None:
            sys.stderr.write(f"Invalid SMILES: {smi}\n")
            return INVALID_SMILES
        if mol.GetNumConformers() == 0:
            rdDepictor.Compute2DCoords(mol)
        mols.append(mol)

    if len(mols) == 1:
        grid_cols, grid_rows = 1, 1
        panel_sx, panel_sy = molecule_span(mols[0], args.pad)
    else:
        grid_cols = min(MAX_GRID_COLS, math.ceil(math.sqrt(len(mols))))
        grid_rows = (len(mols) + grid_cols - 1) // grid_cols
        spans = [molecule_span(m, args.pad) for m in mols]
        panel_sx = max(sx for sx, _ in spans)
        panel_sy = max(sy for _, sy in spans)

    cell_cols, cell_rows, fit_scale = choose_cell_grid(
        panel_sx * grid_cols,
        panel_sy * grid_rows,
        cell_w,
        cell_h,
        args.bond_rows,
        args.min_cols,
        args.min_rows,
        args.max_cols,
        args.max_rows,
    )
    panel_w, panel_h = panel_pixels(
        cell_cols,
        cell_rows,
        grid_cols,
        grid_rows,
        cell_w,
        cell_h,
        args.scale,
    )

    if len(mols) == 1:
        drawer = rdMolDraw2D.MolDraw2DCairo(panel_w, panel_h)
    else:
        drawer = rdMolDraw2D.MolDraw2DCairo(
            panel_w * grid_cols, panel_h * grid_rows, panel_w, panel_h
        )

    opts = drawer.drawOptions()
    opts.padding = DRAW_PADDING
    opts.bondLineWidth = BOND_LINE_WIDTH
    if any(m.GetNumBonds() > 0 for m in mols):
        px_per_row = (panel_h * grid_rows) / cell_rows
        max_fit_bond_px = min(panel_w / panel_sx, panel_h / panel_sy) * RDKIT_BOND_LEN
        bond_px = min(args.bond_rows * fit_scale * px_per_row, max_fit_bond_px)
        if bond_px >= 1.0:
            opts.fixedBondLength = bond_px

    try:
        apply_theme(opts, args.theme)
    except ValueError as exc:
        sys.stderr.write(f"Invalid theme: {exc}\n")
        return BAD_REQUEST
    if len(mols) == 1:
        drawer.DrawMolecule(mols[0])
    else:
        drawer.DrawMolecules(mols)

    drawer.FinishDrawing()
    with open(args.output, "wb") as f:
        f.write(drawer.GetDrawingText())

    emit_json(
        {
            "cols": cell_cols,
            "rows": cell_rows,
        }
    )
    return SUCCESS


if __name__ == "__main__":
    raise SystemExit(main())
