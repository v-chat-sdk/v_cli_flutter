"""Verify the same synthetic status contract on simulator and physical iOS."""

import json
from pathlib import Path
import sys


ABSENT = -25300
EXPECTED = {
    "seed": {
        "seedSlot": 0,
        "seedOverflow": 0,
        "seedControl": 0,
        "liveUpdate": 0,
        "firstConditionalUpdate": 0,
        "competingOldToken": ABSENT,
    },
    "retire": {
        "retireSlot": 0,
        "retireOverflow": 0,
        "oldTokenAfterFence": ABSENT,
        "purgeSlot": 0,
        "overflowBeforeInterruption": 0,
    },
    "reopen": {
        "oldTokenAfterRestart": ABSENT,
        "oldTokenOnPendingPurge": ABSENT,
        "slotAfterRestart": ABSENT,
        "purgeRemainingSlot": 0,
        "remainingSlotAfterPurge": ABSENT,
        "controlBeforeCleanup": 0,
        "purgeControl": 0,
    },
}

for phase, expected in EXPECTED.items():
    receipt = Path(sys.argv[1]) / f"{phase}.json"
    actual = json.loads(receipt.read_text())
    if actual != expected:
        sys.exit(f"{phase} failed: {actual}")
print("Verified exact conditional writes, interrupted purge, and relaunch.")
