"""セットアップと同期が共有する端末の選択操作。"""
from pathlib import Path
import subprocess

import pytest

ROOT = Path(__file__).resolve().parents[1]


@pytest.mark.parametrize(("keys", "choice"), [
    ("\n", 0), ("j\n", 1), ("jk\n", 0),
    ("\x1b[B\n", 1), ("\x1bOB\n", 1), ("j\x1b[A\n", 0), ("j\x1bOA\n", 0),
])
def test_choice(keys, choice):
    result = subprocess.run(
        ["bash", "-euc", 'source scripts/terminal.sh; select_option yes no; echo "choice=$SELECTED"'],
        cwd=ROOT, input=keys, capture_output=True, text=True, check=True,
    )
    assert result.stdout.endswith(f"choice={choice}\n")


def test_incomplete_escape_is_not_confirmation():
    result = subprocess.run(
        ["bash", "-euc", "source scripts/terminal.sh; select_option yes no"],
        cwd=ROOT, input="\x1b[", capture_output=True, text=True,
    )
    assert result.returncode != 0
