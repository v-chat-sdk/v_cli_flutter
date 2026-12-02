"""Verify one completed generated-app trace across bounded sanitized captures."""

import argparse
import json
from pathlib import Path

BYTE_LIMIT = 1024 * 1024
CANARIES = (
    "SYNTHETIC_HTTP_PRIVATE",
    "SYNTHETIC_URL_PRIVATE",
    "SYNTHETIC_SQL_KEY",
    "SYNTHETIC_SQL_VALUE",
)


def read(path):
    with path.open("rb") as file:
        content = file.read(BYTE_LIMIT + 1).decode("utf-8")
    if len(content.encode("utf-8")) > BYTE_LIMIT:
        raise ValueError(f"Evidence exceeded the byte limit ({path.name})")
    if any(canary in content for canary in CANARIES):
        raise ValueError(f"Sensitive fixture content reached {path.name}")
    return content


def events_from_page(path, trace):
    result = json.loads(read(path))
    page = result.get("page", result)
    if (page.get("status") != "current" or page.get("gap") or
            page.get("droppedCount", 0) or page.get("oversized") or
            page.get("truncated")):
        raise ValueError(f"Evidence incomplete ({path.name})")
    rows = [event for event in page["events"] if event.get("traceId") == trace]
    if not rows or any(row["identity"] != page["identity"] for row in rows):
        raise ValueError(f"No matching trace in the selected session ({path.name})")
    return rows


def indexed(events):
    ids = {event["eventId"]: event for event in events}
    if len(ids) != len(events):
        raise ValueError("Duplicate event identities")
    for event in events:
        if event["eventId"] != f'{event["identity"]["instanceId"]}.{event["sequence"]}':
            raise ValueError("An event ID differs from its immutable runtime identity")
    return ids


def verify_journey(events):
    def exactly_one(operation, **fields):
        rows = [
            event for event in events
            if event["operation"] == operation
            and all(event["data"].get(key) == item for key, item in fields.items())
        ]
        if len(rows) != 1:
            raise ValueError(f"Expected one matching {operation} event")
        return rows[0]

    def milestone(operation, scope, after):
        selected = [
            event for event in events
            if event["operation"] == operation
            and event.get("scopeId") == scope
            and event["sequence"] > after
        ]
        if not selected:
            raise ValueError(f"Missing owner-scoped {operation} event")
        return selected[0]["sequence"]

    boot = exactly_one("runtime_ready")
    controller = exactly_one("controller.initializing")
    scope = controller["scopeId"]
    resolved = milestone("resolved", scope, boot["sequence"])
    entered = milestone("entered", scope, boot["sequence"])
    ready = milestone("controller.ready", scope, controller["sequence"])
    failed = exactly_one("request.finished", statusCode=503, outcome="failed",
                         errorCode="http_status_failed")
    retried = exactly_one("request.finished", statusCode=200, outcome="ok")
    commit = exactly_one("transaction.finished", outcome="committed")
    loading = exactly_one("state.changed", state="pending")
    success = exactly_one("state.changed", state="ready")
    removed = milestone("removed", scope, success["sequence"])
    disposed = milestone("controller.disposed", scope, removed)
    closed = milestone("scope_closed", scope, disposed)
    end = exactly_one("journey.finished", outcome="ok")
    steps = [max(resolved, entered), controller["sequence"], ready,
             *[row["sequence"] for row in (loading, failed, retried, commit, success)],
             removed, disposed, closed, end["sequence"]]
    if steps != sorted(set(steps)):
        raise ValueError("Application operation ordering differs")
    if any(row["scopeId"] != scope for row in (loading, failed, retried, commit, success)):
        raise ValueError("Provider operation belongs to another scope")
    attempts = [row["data"].get("operationId") for row in (failed, retried)]
    if not all(attempts) or attempts[0] == attempts[1]:
        raise ValueError("HTTP attempts lack distinct operation IDs")
    if [event["eventId"] for event in events if event["severity"] == "error"] != [failed["eventId"]]:
        raise ValueError("Unexpected recorded failure")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trace", required=True)
    for kind in ("cli", "mcp", "logs", "vector"):
        parser.add_argument(f"--{kind}", required=True, type=Path)
    args = parser.parse_args()
    records = events_from_page(args.logs, args.trace)
    verify_journey(records)
    reference = indexed(records)
    if indexed(events_from_page(args.cli, args.trace)) != reference:
        raise ValueError("CLI fields differ from the selected retained trace")
    if indexed(events_from_page(args.mcp, args.trace)) != reference:
        raise ValueError("MCP fields differ from the selected retained trace")
    vector = indexed([json.loads(line) for line in read(args.vector).splitlines()])
    if vector.keys() != reference.keys():
        raise ValueError("Vector contains missing or unexpected events")
    for event_id, event in reference.items():
        if {key: vector[event_id].get(key) for key in event} != event:
            raise ValueError("Vector changed a canonical field")
    print(json.dumps({
        "schemaVersion": 1,
        "status": "pass",
        "traceId": args.trace,
        "eventCount": len(records),
        "witnesses": ["cli", "mcp", "hostJsonl", "vector"],
    }))


if __name__ == "__main__":
    main()
