#!/usr/bin/env python3
"""Build the bundled starter exercise library (dev-time only; the app never downloads anything).

Source: free-exercise-db by yuhonas (Unlicense / public domain).
Usage: python3 -I tools/build_seed.py <path/to/exercises.json> <output dir>
"""
import json, sys, uuid, subprocess, pathlib

NS = uuid.UUID("6d1c9a3e-5f0b-4e8e-9a51-2b7c0f3e9d11")  # fixed namespace → stable IDs across rebuilds
RAW = "https://raw.githubusercontent.com/yuhonas/free-exercise-db/main/exercises/"

def main(dataset_path, out_dir):
    here = pathlib.Path(__file__).parent
    mapping = json.loads((here / "seed_map.json").read_text(encoding="utf-8"))
    texts = json.loads((here / "seed_text.json").read_text(encoding="utf-8"))
    dataset = {e["id"]: e for e in json.load(open(dataset_path, encoding="utf-8"))}
    out = pathlib.Path(out_dir); out.mkdir(parents=True, exist_ok=True)
    library = []
    for m in mapping:
        src = dataset.get(m["source"]) if m.get("source") else None
        if m.get("source") and not src:
            sys.exit(f"missing dataset id {m['source']} for {m['slug']}")
        frames = []
        if src:
            for i, rel in enumerate(src["images"][:2]):
                name = f"{m['slug']}-{i}.jpg"
                target = out / name
                if not target.exists():
                    subprocess.run(["curl", "-fsSL", "--retry", "5", "--retry-all-errors", "-o", str(target), RAW + rel], check=True)
                frames.append(name)
        library.append({
            "id": str(uuid.uuid5(NS, "exercise:" + m["slug"])),
            "mediaID": str(uuid.uuid5(NS, "media:" + m["slug"])) if frames else None,
            "slug": m["slug"],
            "name": {"en": m["en"], "fa": m["fa"]},
            "aliases": m.get("aliases", []),
            "primary": m["primary"], "secondary": m["secondary"], "equipment": m["equipment"],
            "instructions": {"en": "\n".join(src["instructions"]) if src else "", "fa": texts.get(m["slug"], {}).get("fa", "")},
            "commonMistakes": {"en": texts.get(m["slug"], {}).get("mistakes_en", ""), "fa": texts.get(m["slug"], {}).get("mistakes_fa", "")},
            "frames": frames,
            "tracking": m.get("tracking"),
            "mediaNote": m.get("mediaNote"),
            "attribution": "free-exercise-db (public domain)" if frames else None,
        })
    (out / "library.json").write_text(json.dumps(library, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"{len(library)} exercises, {sum(len(e['frames']) for e in library)} images → {out}")

if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
