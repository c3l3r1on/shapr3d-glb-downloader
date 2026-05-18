#!/usr/bin/env python3
import argparse
import json
import math
import sqlite3
import tempfile
import zipfile
from pathlib import Path


def safe_name(value):
    value = "".join(ch if ch.isalnum() or ch in "._-" else "_" for ch in value)
    value = value.strip("._-")
    return value or "sketch"


def read_workspace(input_path):
    input_path = Path(input_path)
    if input_path.suffix.lower() == ".shapr":
        tmp = tempfile.NamedTemporaryFile(prefix="shapr-workspace-", suffix=".sqlite", delete=False)
        tmp.close()
        with zipfile.ZipFile(input_path) as zf:
            with zf.open("workspace") as src, open(tmp.name, "wb") as dst:
                dst.write(src.read())
        return Path(tmp.name), True
    return input_path, False


def decode_json_blob(value):
    if value is None:
        return None
    if isinstance(value, bytes):
        value = value.decode("utf-8", errors="replace")
    return json.loads(value)


def sketch_rows(conn):
    return conn.execute(
        """
        SELECT SketchID, Name, IsHidden, OrderInList,
               PlaneCenterX, PlaneCenterY, PlaneCenterZ,
               PlaneNormX, PlaneNormY, PlaneNormZ,
               PlaneUDirX, PlaneUDirY, PlaneUDirZ
        FROM SketchControllers
        ORDER BY OrderInList, SketchID
        """
    ).fetchall()


def fetch_curves(conn, sketch_id):
    rows = conn.execute(
        "SELECT CurveID, Data, IsMissingReference FROM SketchCurves WHERE SketchID = ? ORDER BY CurveID",
        (sketch_id,),
    ).fetchall()
    return [
        {
            "curve_id": row["CurveID"],
            "is_missing_reference": bool(row["IsMissingReference"]),
            "data": decode_json_blob(row["Data"]),
        }
        for row in rows
    ]


def fetch_constraints(conn, sketch_id):
    rows = conn.execute(
        "SELECT hex(ConstraintID) AS ConstraintID, Data, IsBroken FROM Constraints WHERE SketchID = ?",
        (sketch_id,),
    ).fetchall()
    return [
        {
            "constraint_id": row["ConstraintID"],
            "is_broken": bool(row["IsBroken"]),
            "data": decode_json_blob(row["Data"]),
        }
        for row in rows
    ]


def fetch_optional_json(conn, table, column, sketch_id):
    try:
        rows = conn.execute(f"SELECT {column} FROM {table} WHERE SketchID = ?", (sketch_id,)).fetchall()
    except sqlite3.OperationalError:
        return []
    values = []
    for row in rows:
        raw = row[0]
        if raw is None:
            continue
        try:
            values.append(decode_json_blob(raw))
        except json.JSONDecodeError:
            values.append({"raw_utf8": raw.decode("utf-8", errors="replace") if isinstance(raw, bytes) else raw})
    return values


def bounds_for_curves(curves):
    xs = []
    ys = []
    for curve in curves:
        data = curve["data"]
        if not isinstance(data, dict):
            continue
        if data.get("type") == 0:
            for key in ("start", "end"):
                point = data.get(key, {})
                xs.append(float(point.get("x", 0.0)))
                ys.append(float(point.get("y", 0.0)))
        elif data.get("type") == 2:
            center = data.get("center", {})
            radius = float(data.get("radius", 0.0))
            x = float(center.get("x", 0.0))
            y = float(center.get("y", 0.0))
            xs.extend([x - radius, x + radius])
            ys.extend([y - radius, y + radius])
        elif data.get("type") == 1:
            for key in ("center", "start", "end"):
                point = data.get(key, {})
                xs.append(float(point.get("x", 0.0)))
                ys.append(float(point.get("y", 0.0)))
        elif data.get("type") == 3:
            for point in data.get("controlPoints", []):
                xs.append(float(point.get("x", 0.0)))
                ys.append(float(point.get("y", 0.0)))
    if not xs or not ys:
        return -0.01, -0.01, 0.01, 0.01
    return min(xs), min(ys), max(xs), max(ys)


def write_svg(path, sketch):
    curves = sketch["curves"]
    min_x, min_y, max_x, max_y = bounds_for_curves(curves)
    margin = max(max_x - min_x, max_y - min_y, 0.001) * 0.08
    min_x -= margin
    min_y -= margin
    max_x += margin
    max_y += margin
    width = max_x - min_x
    height = max_y - min_y

    def sx(x):
        return (float(x) - min_x) * 1000.0

    def sy(y):
        return (max_y - float(y)) * 1000.0

    lines = [
        '<?xml version="1.0" encoding="UTF-8"?>',
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width * 1000.0:.6f} {height * 1000.0:.6f}">',
        '<g fill="none" stroke="black" stroke-width="1" stroke-linecap="round" stroke-linejoin="round">',
    ]
    for curve in curves:
        data = curve["data"]
        if not isinstance(data, dict):
            continue
        if data.get("type") == 0:
            start = data["start"]
            end = data["end"]
            lines.append(
                f'<line x1="{sx(start["x"]):.6f}" y1="{sy(start["y"]):.6f}" '
                f'x2="{sx(end["x"]):.6f}" y2="{sy(end["y"]):.6f}"/>'
            )
        elif data.get("type") == 2:
            center = data["center"]
            radius = float(data["radius"]) * 1000.0
            lines.append(
                f'<circle cx="{sx(center["x"]):.6f}" cy="{sy(center["y"]):.6f}" r="{radius:.6f}"/>'
            )
        elif data.get("type") == 1:
            center = data["center"]
            start = data["start"]
            end = data["end"]
            radius = math.hypot(float(start["x"]) - float(center["x"]), float(start["y"]) - float(center["y"])) * 1000.0
            cross = (float(start["x"]) - float(center["x"])) * (float(end["y"]) - float(center["y"])) - (
                float(start["y"]) - float(center["y"])
            ) * (float(end["x"]) - float(center["x"]))
            sweep = 0 if cross > 0 else 1
            lines.append(
                f'<path d="M {sx(start["x"]):.6f} {sy(start["y"]):.6f} '
                f'A {radius:.6f} {radius:.6f} 0 0 {sweep} {sx(end["x"]):.6f} {sy(end["y"]):.6f}"/>'
            )
        elif data.get("type") == 3:
            points = data.get("controlPoints", [])
            if len(points) == 4 and data.get("degree") == 3:
                lines.append(
                    f'<path d="M {sx(points[0]["x"]):.6f} {sy(points[0]["y"]):.6f} '
                    f'C {sx(points[1]["x"]):.6f} {sy(points[1]["y"]):.6f}, '
                    f'{sx(points[2]["x"]):.6f} {sy(points[2]["y"]):.6f}, '
                    f'{sx(points[3]["x"]):.6f} {sy(points[3]["y"]):.6f}"/>'
                )
            elif points:
                coords = " ".join(f'{sx(p["x"]):.6f},{sy(p["y"]):.6f}' for p in points)
                lines.append(f'<polyline points="{coords}"/>')
    lines.extend(["</g>", "</svg>", ""])
    path.write_text("\n".join(lines), encoding="utf-8")


def write_dxf(path, sketch):
    # Local 2D DXF in millimeters. Shapr stores sketch coordinates in meters in tested files.
    out = ["0", "SECTION", "2", "HEADER", "9", "$INSUNITS", "70", "4", "0", "ENDSEC", "0", "SECTION", "2", "ENTITIES"]
    for curve in sketch["curves"]:
        data = curve["data"]
        if not isinstance(data, dict):
            continue
        if data.get("type") == 0:
            start = data["start"]
            end = data["end"]
            out.extend(
                [
                    "0",
                    "LINE",
                    "8",
                    "SKETCH",
                    "10",
                    f"{float(start['x']) * 1000.0:.9f}",
                    "20",
                    f"{float(start['y']) * 1000.0:.9f}",
                    "30",
                    "0.0",
                    "11",
                    f"{float(end['x']) * 1000.0:.9f}",
                    "21",
                    f"{float(end['y']) * 1000.0:.9f}",
                    "31",
                    "0.0",
                ]
            )
        elif data.get("type") == 2:
            center = data["center"]
            out.extend(
                [
                    "0",
                    "CIRCLE",
                    "8",
                    "SKETCH",
                    "10",
                    f"{float(center['x']) * 1000.0:.9f}",
                    "20",
                    f"{float(center['y']) * 1000.0:.9f}",
                    "30",
                    "0.0",
                    "40",
                    f"{float(data['radius']) * 1000.0:.9f}",
                ]
            )
        elif data.get("type") == 1:
            center = data["center"]
            start = data["start"]
            end = data["end"]
            radius = math.hypot(float(start["x"]) - float(center["x"]), float(start["y"]) - float(center["y"]))
            start_angle = math.degrees(math.atan2(float(start["y"]) - float(center["y"]), float(start["x"]) - float(center["x"])))
            end_angle = math.degrees(math.atan2(float(end["y"]) - float(center["y"]), float(end["x"]) - float(center["x"])))
            out.extend(
                [
                    "0",
                    "ARC",
                    "8",
                    "SKETCH",
                    "10",
                    f"{float(center['x']) * 1000.0:.9f}",
                    "20",
                    f"{float(center['y']) * 1000.0:.9f}",
                    "30",
                    "0.0",
                    "40",
                    f"{radius * 1000.0:.9f}",
                    "50",
                    f"{start_angle:.9f}",
                    "51",
                    f"{end_angle:.9f}",
                ]
            )
        elif data.get("type") == 3:
            points = data.get("controlPoints", [])
            knots = []
            for knot, multiplicity in zip(data.get("knots", []), data.get("multiplicities", [])):
                knots.extend([float(knot)] * int(multiplicity))
            out.extend(
                [
                    "0",
                    "SPLINE",
                    "8",
                    "SKETCH",
                    "70",
                    "0",
                    "71",
                    str(int(data.get("degree", 3))),
                    "72",
                    str(len(knots)),
                    "73",
                    str(len(points)),
                    "74",
                    "0",
                ]
            )
            for knot in knots:
                out.extend(["40", f"{knot:.9f}"])
            for point in points:
                out.extend(
                    [
                        "10",
                        f"{float(point['x']) * 1000.0:.9f}",
                        "20",
                        f"{float(point['y']) * 1000.0:.9f}",
                        "30",
                        "0.0",
                    ]
                )
    out.extend(["0", "ENDSEC", "0", "EOF", ""])
    path.write_text("\n".join(out), encoding="ascii")


def main():
    parser = argparse.ArgumentParser(description="Extract sketches from a Shapr3D .shapr workspace.")
    parser.add_argument("input", help=".shapr file or extracted workspace SQLite file")
    parser.add_argument("-o", "--output", help="output directory")
    args = parser.parse_args()

    input_path = Path(args.input)
    output_dir = Path(args.output) if args.output else Path(f"{safe_name(input_path.stem)}_sketches")
    output_dir.mkdir(parents=True, exist_ok=True)

    workspace, cleanup = read_workspace(input_path)
    try:
        conn = sqlite3.connect(workspace)
        conn.row_factory = sqlite3.Row
        sketches = []
        for row in sketch_rows(conn):
            name_raw = row["Name"]
            name = name_raw.decode("utf-8", errors="replace") if isinstance(name_raw, bytes) else str(name_raw)
            sketch = {
                "sketch_id": row["SketchID"],
                "name": name,
                "is_hidden": bool(row["IsHidden"]),
                "order_in_list": row["OrderInList"],
                "plane": {
                    "center": [row["PlaneCenterX"], row["PlaneCenterY"], row["PlaneCenterZ"]],
                    "normal": [row["PlaneNormX"], row["PlaneNormY"], row["PlaneNormZ"]],
                    "u_dir": [row["PlaneUDirX"], row["PlaneUDirY"], row["PlaneUDirZ"]],
                },
                "curves": fetch_curves(conn, row["SketchID"]),
                "constraints": fetch_constraints(conn, row["SketchID"]),
                "sketch_curve_properties": fetch_optional_json(conn, "SketchCurveProperties", "Data", row["SketchID"]),
                "constraint_point_properties": fetch_optional_json(conn, "ConstraintPointProperties", "Data", row["SketchID"]),
                "construction_curves": fetch_optional_json(conn, "ConstructionSketches", "ConstructionCurves", row["SketchID"]),
            }
            sketches.append(sketch)

            base = f"{int(row['SketchID'])}_{safe_name(name)}"
            (output_dir / f"{base}.json").write_text(json.dumps(sketch, indent=2, ensure_ascii=False), encoding="utf-8")
            write_svg(output_dir / f"{base}.svg", sketch)
            write_dxf(output_dir / f"{base}.dxf", sketch)

        summary = {
            "source": str(input_path),
            "workspace": "workspace SQLite inside .shapr" if input_path.suffix.lower() == ".shapr" else str(input_path),
            "units": "Shapr sketch coordinates appear to be meters; DXF/SVG export scales to millimeters.",
            "supported_curve_types": {"0": "line", "1": "arc", "2": "circle", "3": "spline/bezier"},
            "sketch_count": len(sketches),
            "sketches": [
                {
                    "sketch_id": item["sketch_id"],
                    "name": item["name"],
                    "is_hidden": item["is_hidden"],
                    "curves": len(item["curves"]),
                    "constraints": len(item["constraints"]),
                }
                for item in sketches
            ],
        }
        (output_dir / "summary.json").write_text(json.dumps(summary, indent=2, ensure_ascii=False), encoding="utf-8")
        print(f"Saved: {output_dir}")
        print(f"Sketches: {len(sketches)}")
    finally:
        if cleanup:
            workspace.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
