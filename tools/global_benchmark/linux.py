"""Compare two Linux release builds using isolated, offline profiles.

Usage from the repository root under X11 or Xvfb:
python3 tools/global_benchmark/linux.py BASE_SHA
"""
import json
import os
import statistics
import subprocess
import sys
import tempfile
from pathlib import Path


def replace(path, before, after):
    src = path.read_text()
    if src.count(before) != 1:
        raise RuntimeError(f"Unexpected instrumentation point in {path}: {before}")
    path.write_text(src.replace(before, after))


def build(root, rev):
    # Only modify temporary worktrees. The production binary has no test mode.
    subprocess.run(["git", "worktree", "add", "--detach", str(root), rev], check=True)
    lib = root / "lib"
    replace(lib / "main.dart", "await JiruHubDirectory.ensureInitialized();", """
      await JiruHubDirectory.ensureInitialized(
        documentsDirectory: Directory(Platform.environment['ERI_FIXTURE']!),
        cacheDirectory: Directory(Platform.environment['ERI_FIXTURE']! + '/cache'),
      );""")
    storage = lib / "utils/jiruhub_storage.dart"
    replace(storage, "_initSetting(SettingKey.autoCheckUpdate, true)",
            "_initSetting(SettingKey.autoCheckUpdate, false)")
    replace(storage, "_initSetting(SettingKey.homeConsentAnswered, false)",
            "_initSetting(SettingKey.homeConsentAnswered, true)")
    replace(lib / "main.dart", "await JiruHubStorage.ensureInitialized();",
            """await JiruHubStorage.ensureInitialized();
    stderr.writeln('ERI_STORAGE ' + DateTime.now().microsecondsSinceEpoch.toString());""")
    home = lib / "views/pages/home_page.dart"
    home.write_text("import 'dart:io' as bench;\nimport 'dart:ui' as ui;\n" + home.read_text())
    replace(home, "c = Get.put(HomePageController());", r"""
    c = Get.put(HomePageController());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final ready = DateTime.now().microsecondsSinceEpoch;
      if (!mounted) throw StateError('Home unmounted');
      int frames = 0;
      WidgetsBinding.instance.addPersistentFrameCallback((_) => frames++);
      int ticks() {
        final raw = bench.File('/proc/self/stat').readAsStringSync();
        final data = raw.substring(raw.lastIndexOf(')')+2).split(' ');
        return int.parse(data[11]) + int.parse(data[12]);
      }
      await Future<void>.delayed(const Duration(milliseconds:1800));
      final cpu = ticks(), initial = frames;
      await Future<void>.delayed(const Duration(seconds:2));
      final elapsed = ticks() - cpu;
      final rss = bench.ProcessInfo.currentRss;
      bench.stderr.writeln('ERI_READY $ready $rss $elapsed ${frames-initial}');
      await WidgetsBinding.instance.exitApplication(ui.AppExitType.required);
    });""")
    subprocess.run(["flutter", "pub", "get", "--enforce-lockfile"], cwd=root, check=True)
    subprocess.run(["flutter", "build", "linux", "--release", "--no-pub",
                    "--dart-define=SAMEERI_YOUTUBE_APP_ID=com.skcontreras.sameeri"],
                   cwd=root, check=True)
    return root / "build/linux/x64/release/bundle/sameeri"


def sample(binary, profile):
    import time
    profile.mkdir(exist_ok=True)
    env = dict(os.environ, ERI_FIXTURE=str(profile), HOME=str(profile),
               XDG_CACHE_HOME=str(profile / '.cache'), XDG_CONFIG_HOME=str(profile / '.config'),
               XDG_DATA_HOME=str(profile / '.local/share'), LIBGL_ALWAYS_SOFTWARE='1')
    before = time.time_ns() // 1000
    run = subprocess.run([str(binary)], cwd=binary.parent, env=env, capture_output=True,
                         text=True, timeout=40)
    lines = run.stderr.splitlines()
    try:
        if run.returncode or 'Flutter error:' in run.stderr or 'Startup failed' in run.stderr:
            raise ValueError('application failed')
        storage = int(next(x for x in lines if x.startswith('ERI_STORAGE ')).split()[1])
        ready, rss, ticks, frames = map(int, next(
            x for x in lines if x.startswith('ERI_READY ')).split()[1:])
    except (StopIteration, ValueError):
        print(run.stderr[-3000:], flush=True)
        raise
    return dict(storage_ms=(storage-before)/1000, home_ms=(ready-before)/1000,
                rss_mib=round(rss/1048576,2), idle_cpu_ms=ticks*1000/os.sysconf('SC_CLK_TCK'),
                idle_frames=frames)


def main(base):
    with tempfile.TemporaryDirectory(prefix='eri-benchmark-') as temp:
        work = Path(temp)
        roots = [work/'original', work/'integrated']
        try:
            binaries = [build(root, rev) for root, rev in zip(roots, [base, "HEAD"])]
            samples = [[], []]
            for n in range(6):
                for i in ([0, 1] if n % 2 == 0 else [1, 0]):
                    row = sample(binaries[i], work / f'profile-{i}')
                    print('ERI_SAMPLE', roots[i].name, n, json.dumps(row), flush=True)
                    if n:
                        samples[i].append(row)
            for root, rows in zip(roots, samples):
                print('ERI_MEDIAN', root.name, json.dumps({
                    k: statistics.median(x[k] for x in rows) for k in rows[0]}), flush=True)
        finally:
            for root in roots:
                if (root / '.git').exists():
                    subprocess.run(['git','worktree','remove','--force',str(root)],check=True)


if __name__ == '__main__':
    main(sys.argv[1])
