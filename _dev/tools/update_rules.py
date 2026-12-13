"""Build data in a staging copy and publish only after both Lua 5.4 simulations pass."""
from datetime import datetime
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from _localenv import require

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "2pick"
BACKUP = ROOT / "_dev/backup"


def run(directory, tool, *args):
    subprocess.run([sys.executable, "_dev/tools/" + tool + ".py", *args], cwd=directory, check=True)


def main():
    exclusive = Path(require("YDK_DECK_DIR", "轮抽卡组目录")).resolve() / "exclusive.ydk"
    if not exclusive.is_file():
        raise SystemExit(f"找不到 {exclusive}")
    if sys.argv[1:] == ["--exclusive"]:
        run(ROOT, "make_exclusive", "--ydk", exclusive)
        return
    base = BACKUP / "_pool_backup/408-full-2386.cdb"
    if not base.is_file():
        base = Path(require("SRC_408_CDB", "全量 408 卡库")).resolve()
    if not base.is_file() or base.samefile(DATA / "408.cdb"):
        raise SystemExit("请指定独立的全量 408 卡库，避免反复缩小候选池")
    BACKUP.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=BACKUP) as tmp:
        stage = Path(tmp)
        for name in ("2pick", "replay", "_dev/tools", "_dev/data", "scripts"):
            shutil.copytree(ROOT / name, stage / name)
        shutil.copy2(ROOT / "port_2pick.py", stage)
        snapshot = stage / "_dev/backup/_pool_backup/408-full-2386.cdb"
        snapshot.parent.mkdir(parents=True)
        shutil.copy2(base, snapshot)
        for tool in ("make_draft_pool", "make_cardnames", "make_ritual", "make_combo"):
            run(stage, tool)
        run(stage, "make_exclusive", "--ydk", exclusive)
        subprocess.run([sys.executable, "scripts/check-rules.py"], cwd=stage, check=True)
        for args in ([], ["--force-exile"]):
            run(stage, "sim_pick", "-n", "300", *args)
        backup = BACKUP / datetime.now().strftime("rules-%Y%m%d-%H%M%S-%f")
        shutil.copytree(DATA, backup)
        changed = []
        try:
            for name in ("408.cdb", "cardnames.txt", "ritual.lua", "combo.lua", "exclusive.lua"):
                os.replace(stage / "2pick" / name, DATA / name)
                changed.append(name)
        except BaseException:
            for name in changed:
                shutil.copy2(backup / name, DATA / name)
            raise
        print(f"已通过两组轮抽自检，旧数据备份在 {backup}")


if __name__ == "__main__":
    main()
