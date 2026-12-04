# SPDX-License-Identifier: LGPL-3.0-or-later
"""Read BVRAW_FORMAT_1 and BVRAW_FORMAT_3 into the shared board model.

BVR1 stores tabular sections with coordinates in inches. BVR3 uses
named records in mils. BVR3 exporters may use either local or board
coordinates for pin origins.
Format behavior cross-checked against OpenBoardView's readers.
"""

import csv
from dataclasses import dataclass, field
from math import hypot, isfinite
from pathlib import Path

from .gencad_parser import BoardModel, Component, Shape

_SIDE = {"T": "TOP", "B": "BOTTOM", "O": "TOP"}
_NO_NET = {"", "NC", "N/C", "UNCONNECTED"}
_PIN_FIELDS = {"PIN_NUMBER", "PIN_NAME", "PIN_ORIGIN", "PIN_NET", "PIN_SIDE"}


def sniff(_head: bytes, text: str) -> bool:
    return text.lstrip("\ufeff \t\r\n").startswith("BVRAW_FORMAT_")


@dataclass
class _Part:
    name: str
    side: str = ""
    origin: tuple[float, float] = (0.0, 0.0)
    outline: list[tuple[float, float]] = field(default_factory=list)
    pins: list[tuple[str, float, float, str, str]] = field(default_factory=list)


def _points(text: str, scale: float = 1.0) -> list[tuple[float, float]]:
    values = [float(token) * scale for token in text.replace(",", " ").split()]
    if len(values) % 2 or not all(isfinite(value) for value in values):
        raise ValueError("invalid coordinate pairs")
    return list(zip(values[::2], values[1::2]))


def _write_part(model: BoardModel, part: _Part, off_face_pins: dict) -> None:
    if part.name in model.components:
        raise ValueError(f"duplicate part {part.name}")
    if part.side not in _SIDE:
        raise ValueError(f"invalid side on part {part.name}")
    origin_x, origin_y = part.origin
    shape = Shape(name=f"_bvr_{part.name}")
    if part.outline:
        xs, ys = zip(*part.outline)
        shape.bbox_override = min(xs), min(ys), max(xs), max(ys)
    pin_nets = {}
    for name, x, y, net, side in part.pins:
        connected = net if net.upper() not in _NO_NET else ""
        if name in pin_nets and pin_nets[name] != connected:
            raise ValueError(f"conflicting nets for {part.name}.{name}")
        pin_nets[name] = connected
        shape.pins.append((name, x, y))
        if side in ("T", "B") and _SIDE[side] != _SIDE[part.side]:
            off_face_pins[(part.name, name)] = _SIDE[side]
    for name, net in pin_nets.items():
        if net:
            model.signals.setdefault(net, []).append((part.name, name))
    model.shapes[shape.name] = shape
    props = {"Mounting side": "Both sides"} if part.side == "O" else {}
    model.components[part.name] = Component(
        refdes=part.name, x=origin_x, y=origin_y, layer=_SIDE[part.side],
        shape=shape.name, props=props,
    )


def _absolute_pin_origins(parts: list[_Part]) -> bool:
    """Use one vote per placed part, so a large BGA cannot dominate."""
    votes = 0
    for part in parts:
        if part.origin == (0.0, 0.0) or not part.pins:
            continue
        ox, oy = part.origin
        x = sum(pin[1] for pin in part.pins) / len(part.pins)
        y = sum(pin[2] for pin in part.pins) / len(part.pins)
        relative_distance = hypot(x, y)
        absolute_distance = hypot(x - ox, y - oy)
        votes += (relative_distance > absolute_distance) - (relative_distance < absolute_distance)
    return votes > 0


def _center_pins(part: _Part, origin: tuple[float, float]) -> None:
    ox, oy = origin
    part.pins = [(name, x - ox, y - oy, net, side) for name, x, y, net, side in part.pins]


def _read_v3(lines, model: BoardModel, outlines: list, off_face_pins: dict) -> None:
    parts = []
    part = None
    pin = {}
    for line in lines:
        fields = line.split(maxsplit=1)
        if not fields:
            continue
        key = fields[0]
        value = fields[1] if len(fields) == 2 else ""
        if key == "PART_NAME":
            if pin:
                raise ValueError("missing PIN_END before next part")
            # Some exporters list unfitted, padless parts without a terminator.
            if part and (part.pins or part.outline):
                raise ValueError(f"missing PART_END for {part.name}")
            if not value:
                raise ValueError("missing part reference")
            part = _Part(value)
        elif key in {"OUTLINE_POINTS", "OUTLINE_SEGMENTED"}:
            if pin or (part and (part.pins or part.outline)):
                raise ValueError("missing pin or part terminator before outline")
            points = _points(value)
            if key == "OUTLINE_POINTS" and len(points) >= 2:
                if len(points) > 2 and points[0] != points[-1]:
                    points.append(points[0])
                outlines.append(points)
            elif key == "OUTLINE_SEGMENTED":
                if len(points) % 2:
                    raise ValueError("invalid segmented outline")
                outlines.extend(zip(points[::2], points[1::2]))
        elif part is not None:
            if key == "PART_SIDE":
                part.side = value
            elif key == "PART_ORIGIN":
                (part.origin,) = _points(value)
            elif key == "PART_OUTLINE_RELATIVE":
                part.outline = _points(value)
            elif key == "PIN_ID":
                if pin:
                    raise ValueError(f"missing PIN_END in {part.name}")
            elif key in _PIN_FIELDS:
                pin[key] = value
            elif key == "PIN_END":
                name = pin.get("PIN_NUMBER") or pin.get("PIN_NAME")
                side = pin.get("PIN_SIDE") or part.side
                if not name or side not in _SIDE:
                    raise ValueError(f"missing pin name or valid side in {part.name}")
                ((x, y),) = _points(pin.get("PIN_ORIGIN", ""))
                part.pins.append((name, x, y, pin.get("PIN_NET", ""), side))
                pin.clear()
            elif key == "PART_END":
                if pin:
                    raise ValueError(f"missing PIN_END in {part.name}")
                parts.append(part)
                part = None
        elif key == "PIN_END" or key in _PIN_FIELDS:
            raise ValueError("pin outside a part")
    if pin or (part and (part.pins or part.outline)):
        raise ValueError("incomplete part at end of file")
    absolute = _absolute_pin_origins(parts)
    for part in parts:
        if absolute:
            _center_pins(part, part.origin)
        if part.origin == (0.0, 0.0) and part.pins:
            # This is a common placeholder. Give the renderer a usable
            # component center while retaining every pad's world position.
            origin = (sum(pin[1] for pin in part.pins) / len(part.pins),
                      sum(pin[2] for pin in part.pins) / len(part.pins))
            _center_pins(part, origin)
            ox, oy = origin
            part.outline = [(x - ox, y - oy) for x, y in part.outline]
            part.origin = origin
        _write_part(model, part, off_face_pins)


def _read_v1(lines, model: BoardModel, outlines: list, off_face_pins: dict) -> None:
    section = ""
    first_row = False
    parts: dict[str, _Part] = {}
    contour: list[tuple[float, float]] = []
    for line in lines:
        if not line:
            continue
        if line.startswith("<<") and line.endswith(">>"):
            section = line[2:-2].lower()
            first_row = True
            continue
        fields = next(csv.reader([line], delimiter="\t")) if "\t" in line else line.split()
        fields = [cell.strip() for cell in fields]
        if section == "layout" and not line.startswith("#"):
            try:
                ((x, y),) = _points(" ".join(fields), 1000.0)
            except ValueError:
                if not first_row:
                    raise
            else:
                contour.append((x, y))
        elif section == "pin" and len(fields) >= 7 and fields[1] in {"(T)", "(B)", "(O)"}:
            name, side, _, pin, x, y, _ = fields[:7]
            net = fields[7] if len(fields) > 7 else ""
            ((px, py),) = _points(f"{x} {y}", 1000.0)
            part = parts.setdefault(name, _Part(name, side[1]))
            part.pins.append((pin, px, py, net, side[1]))
        elif section == "nail" and len(fields) >= 7 and fields[5] in {"(T)", "(B)", "(O)"}:
            number, x, y, _, _, side, _ = fields[:7]
            name = f"${number}"
            if name in parts:
                raise ValueError(f"duplicate test point {name}")
            ((px, py),) = _points(f"{x} {y}", 1000.0)
            net = fields[7] if len(fields) > 7 else ""
            parts[name] = _Part(name, side[1], pins=[("1", px, py, net, side[1])])
        first_row = False
    if len(contour) >= 2:
        if len(contour) > 2 and contour[0] != contour[-1]:
            contour.append(contour[0])
        outlines.append(contour)
    for part in parts.values():
        # Normalize the absolute V1 pin positions to a component origin.
        _, x, y, _, _ = part.pins[0]
        part.origin = (x, y)
        _center_pins(part, part.origin)
        _write_part(model, part, off_face_pins)


def parse(path: Path) -> BoardModel:
    model = BoardModel()
    outlines: list = []
    off_face_pins: dict[tuple[str, str], str] = {}
    with Path(path).open(encoding="utf-8-sig", errors="replace") as stream:
        lines = (line.strip() for line in stream)
        header = next((line for line in lines if line), "")
        reader = {"BVRAW_FORMAT_1": _read_v1, "BVRAW_FORMAT_3": _read_v3}.get(header)
        if reader is None:
            raise ValueError(f"{path.name}: expected BVRAW_FORMAT_1 or BVRAW_FORMAT_3")
        try:
            reader(lines, model, outlines, off_face_pins)
        except ValueError as exc:
            raise ValueError(f"{path.name}: invalid BVR data ({exc})") from exc
    if not model.components and not outlines:
        raise ValueError(f"{path.name}: BVR contains no board geometry")
    model.outline_segments = outlines
    model.pin_layers = off_face_pins
    return model
