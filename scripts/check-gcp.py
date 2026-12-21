#!/usr/bin/env python3
"""Collect only public machine specs and selected quota data. No VM operations."""
import json
import os
from pathlib import Path
import subprocess
import sys


def gcloud(*args):
    result = subprocess.run(
        ["gcloud", *args, "--quiet", "--format=json"],
        env={**os.environ, "CLOUDSDK_CORE_DISABLE_PROMPTS": "1"},
        check=True, text=True, stdout=subprocess.PIPE, timeout=90)
    return json.loads(result.stdout)


def collect(project):
    enabled = gcloud("services", "list", "--enabled", "--filter=config.name=compute.googleapis.com",
                     "--project", project)
    if not enabled:
        sys.exit("Compute Engine API is not enabled. No settings changed.")
    rows = []
    for region in ("us-west4", "europe-west10", "northamerica-northeast2"):
        info = gcloud("compute", "regions", "describe", region, "--project", project)
        quotas = {q["metric"]: q["limit"] - q["usage"] for q in info["quotas"]
                  if q["metric"] in {"CPUS", "PREEMPTIBLE_CPUS", "SSD_TOTAL_GB",
                                    "DISKS_TOTAL_GB", "IN_USE_ADDRESSES", "INSTANCES"}}
        rows.append({"region": region, "remaining": quotas,
                     "zones": sorted(z.split("/")[-1] for z in info["zones"])})
    machines = gcloud("compute", "machine-types", "list", "--project", project,
                      "--filter=name=(e2-standard-8 e2-standard-16)")
    for row in rows:
        row["types"] = {zone: sorted(m["name"] for m in machines
                                     if m["zone"].split("/")[-1] == zone)
                        for zone in row.pop("zones")}
    return {"project": project, "regions": rows}


def main():
    project = subprocess.check_output(
        ["gcloud", "config", "get-value", "project"], text=True).strip()
    if not project or project == "(unset)":
        sys.exit("Select the build project in gcloud first.")
    print(f"Read-only check: {project}", flush=True)
    data = collect(project)
    dest = Path(__file__).resolve().parents[2] / "roms/s3-sh/chatgpt/generated/gcp-check.json"
    dest.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    dest.write_text(json.dumps(data, indent=2) + "\n")
    print(dest)


if __name__ == "__main__":
    os.umask(0o077)
    try:
        main()
    except (subprocess.SubprocessError, OSError, ValueError) as exc:
        sys.exit(str(exc))
