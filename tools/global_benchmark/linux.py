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
    # Supply only the RAM hint in the instrumented candidate. All real
    # resource policies and events are still handled by the application.
    if rev == "HEAD" and os.environ.get("ERI_BUDGET_8G") == "1":
        replace(lib / "main.dart", "ResourceBudget.linuxMemory().then<void>",
                "Future<int?>.value(8192).then<void>")
    probe = Path(__file__).with_name('workload.dart')
    (lib / 'global_workload.dart').write_text(probe.read_text())
    for file in ['main.dart', 'views/pages/home_page.dart', 'views/pages/main_page.dart',
                 'views/pages/search/unified_catalog.dart']:
        target = lib / file
        target.write_text("import 'package:jiruhub/global_workload.dart' as workload;\n" + target.read_text())
    replace(lib / 'views/pages/main_page.dart', 'windowManager.addListener(this);',
            'windowManager.addListener(this); workload.attach(_go);')
    replace(lib / 'views/pages/search/unified_catalog.dart', 'final group = groups[index];',
            'if (index == 0) workload.grid(groups.length); final group = groups[index];')
    storage = lib / "utils/jiruhub_storage.dart"
    replace(storage, "_initSetting(SettingKey.autoCheckUpdate, true)",
            "_initSetting(SettingKey.autoCheckUpdate, false)")
    replace(storage, "_initSetting(SettingKey.homeConsentAnswered, false)",
            "_initSetting(SettingKey.homeConsentAnswered, true)")
    replace(lib / "main.dart", "await JiruHubStorage.ensureInitialized();",
            """await JiruHubStorage.ensureInitialized();
    stderr.writeln('ERI_STORAGE ' + DateTime.now().microsecondsSinceEpoch.toString());\n    await workload.seed();""")
    home = lib / "views/pages/home_page.dart"
    home.write_text("import 'dart:io' as bench;\nimport 'dart:ui' as ui;\n" + home.read_text())
    replace(home, "c = Get.put(HomePageController());", r"""
    c = Get.put(HomePageController());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final ready = DateTime.now().microsecondsSinceEpoch;
      if (!mounted) throw StateError('Home unmounted');
      if (workload.enabled) {
        await workload.run();
        return;
      }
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


def sample(binary, profile, load=False, stress=False):
    import time
    profile.mkdir(exist_ok=True)
    if load:
        (profile/'fixture').touch()
    env = dict(os.environ, ERI_FIXTURE=str(profile), HOME=str(profile),
               ERI_STRESS=str(int(stress)),
               ERI_WORKLOAD=str(int(load)), ERI_IMAGE=str(Path('assets/images/scene-example.webp').resolve()),
               XDG_CACHE_HOME=str(profile / '.cache'), XDG_CONFIG_HOME=str(profile / '.config'),
               XDG_DATA_HOME=str(profile / '.local/share'), LIBGL_ALWAYS_SOFTWARE='1')
    before = time.time_ns() // 1000
    run = subprocess.run([str(binary)], cwd=binary.parent, env=env, capture_output=True,
                         text=True, timeout=135 if stress else 65 if load else 40)
    lines = run.stderr.splitlines()
    try:
        if run.returncode or 'Flutter error:' in run.stderr or 'startup failed' in run.stderr.lower():
            raise ValueError('application failed')
        storage = int(next(x for x in lines if x.startswith('ERI_STORAGE ')).split()[1])
        if load:
            result = json.loads(next(s for s in lines if s.startswith('ERI_LOAD '))[9:])
            result['hz'] = os.sysconf('SC_CLK_TCK')
            return result
        ready, rss, ticks, frames = map(int, next(
            x for x in lines if x.startswith('ERI_READY ')).split()[1:])
    except (StopIteration, ValueError):
        print(run.stderr[-3000:], flush=True)
        raise
    return dict(storage_ms=(storage-before)/1000, home_ms=(ready-before)/1000,
                rss_mib=round(rss/1048576,2), idle_cpu_ms=ticks*1000/os.sysconf('SC_CLK_TCK'),
                idle_frames=frames)


def summary(rows):
    def median(fn):
        return round(statistics.median(fn(row) for row in rows), 2)

    mib = 1 << 20
    result = {
        'first_grid_ms': median(lambda r: r['cycles'][0]['grid'] / 1000),
        'active_cpu_ms': median(lambda r: (r['cycles'][-1]['ticks'] - r['before']['ticks']) * 1000 / r['hz']),
        'rss_mib': median(lambda r: r['cycles'][-1]['rss'] / mib),
        'rss_delta_cycles_2_to_4_mib': median(lambda r: (r['cycles'][-1]['rss'] - r['cycles'][1]['rss']) / mib),
        'cache_mib': median(lambda r: r['cycles'][-1]['cache'] / mib),
        'hidden_cache_mib': median(lambda r: r['idle']['cache'] / mib),
        'hidden_rss_mib': median(lambda r: r['idle']['rss'] / mib),
        'hidden_cpu_ms': median(lambda r: (r['idle']['ticks'] - r['hidden']['ticks']) * 1000 / r['hz']),
        'hidden_frames': median(lambda r: r['idle']['frames'] - r['hidden']['frames']),
        'image_requests': median(lambda r: r['idle']['httpImages']),
    }
    if all(row.get('timings', 0) for row in rows):
        result['ui_p95_ms'] = median(lambda r: r['uiP95Us'] / 1000)
        result['raster_p95_ms'] = median(lambda r: r['rasterP95Us'] / 1000)
    return result


def validate_recovery(row):
    limits = [row[key]['limit'] for key in ('before', 'idle', 'resumed', 'pressure', 'recovered')]
    if limits != [mib << 20 for mib in (48, 16, 48, 16, 48)]:
        raise ValueError(f'Unexpected limits in the 8 GiB profile: {limits}')
    if len(row['cycles']) != 12 or row['idle']['sources'] != 3 or not row['idle']['httpImages']:
        raise ValueError('Incomplete navigation stress run')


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
            loads = [[], []]
            for n in range(3):
                for i in ([1, 0] if n % 2 == 0 else [0, 1]):
                    row = sample(binaries[i], work / f'loaded-{i}-{n}', load=True)
                    print('ERI_LOADED', roots[i].name, n, json.dumps(row), flush=True)
                    loads[i].append(row)
            for root, rows in zip(roots, loads):
                print('ERI_ACTIVE', root.name, json.dumps(summary(rows)), flush=True)
            if os.environ.get('ERI_BUDGET_8G') == '1':
                row = sample(binaries[1], work / 'recovery', load=True, stress=True)
                print('ERI_RECOVERY integrated', json.dumps(row), flush=True)
                validate_recovery(row)
        finally:
            for root in roots:
                if (root / '.git').exists():
                    subprocess.run(['git','worktree','remove','--force',str(root)],check=True)


if __name__ == '__main__':
    main(sys.argv[1])
