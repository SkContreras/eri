"""Check a Windows playback.log recorded with off --software --memory --observe-rest."""

import argparse
from pathlib import Path
import re


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--gpu", type=int, default=0, help="DXGI adapter index")
    parser.add_argument("--max-extra-mib", type=int, required=True)
    args = parser.parse_args()
    if args.max_extra_mib < 0 or args.gpu < 0:
        parser.error("Expected a non-negative limit and adapter index")

    log = args.log.read_text(encoding="utf-8-sig")
    if not (
        re.search(r"^\d+ PASS$", log, re.M)
        and "mode=software render=software hwdec=no" in log
        and re.search(r"timeMs=\d+ hw=no .* valid=true", log)
    ):
        parser.error("Missing successful software playback")

    # Check one adapter. Windows can expose the same memory through several
    # outputs. An unavailable counter (-1) must never look like a release.
    pattern = re.compile(
        rf"\bgpu{args.gpu}=(\S+) local=\d+ budget=\d+ nonlocal=(\d+)\b"
    )
    samples = {}
    adapters = set()
    for line in log.splitlines():
        phase = re.match(r"^\d+ (start|play|released|rest\d+s) mem ", line)
        if not phase:
            continue
        counter = pattern.search(line)
        if not counter:
            parser.error(f"Missing non-local counter for gpu{args.gpu}")
        adapters.add(counter[1])
        samples.setdefault(phase[1], []).append(int(counter[2]))

    rest = [f"rest{i}s" for i in range(10, 61, 10)]
    required = {"start", "play", "released", *rest}
    if len(adapters) != 1 or not required.issubset(samples):
        parser.error("Incomplete samples or adapter change")
    start = samples["start"][0]
    peak = max(samples["play"])
    if peak <= start:
        parser.error("No observed non-local growth on this adapter")
    extra = max(samples[k][-1] for k in rest) - start
    mib = 1024 * 1024
    print(
        f"gpu{args.gpu} {next(iter(adapters))} MiB "
        f"start={start / mib:.2f} play={peak / mib:.2f} "
        f"released={samples['released'][-1] / mib:.2f} "
        f"rest60s={samples['rest60s'][-1] / mib:.2f} maxExtra={extra / mib:.2f}"
    )
    if extra > args.max_extra_mib * mib:
        raise SystemExit("FAIL retained non-local memory above limit")
    print("PASS software memory")


if __name__ == "__main__":
    main()
