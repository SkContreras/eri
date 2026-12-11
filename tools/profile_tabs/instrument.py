"""Instrument only a disposable Linux checkout without changing the policies."""
from pathlib import Path
import shutil
import sys

lib = Path(sys.argv[1]) if len(sys.argv)>1 else Path("lib")
shutil.copyfile(Path(__file__).with_name("probe.dart"), lib/"eri_probe.dart")
def patch(path, pairs):
    file = lib / path
    data = file.read_text()
    for needle, repl in pairs:
        if data.count(needle)!=1: raise RuntimeError(f"{path}: {needle!r} found {data.count(needle)} times")
        data=data.replace(needle,repl)
    file.write_text("import 'package:jiruhub/eri_probe.dart' as eriProbe;\n"+data)

def event(needle, name):
    return (needle,needle+"\n    eriProbe.hit('"+name+"');")

patch("main.dart",[
    ("await JiruHubDirectory.ensureInitialized();", """await JiruHubDirectory.ensureInitialized(
      documentsDirectory: Directory('${eriProbe.root}/documents'),
      cacheDirectory: Directory('${eriProbe.root}/cache'),
    );"""),
    ("await JiruHubStorage.ensureInitialized();","await JiruHubStorage.ensureInitialized();\n    await eriProbe.seed();"),
])
patch("views/pages/main_page.dart",[
    ("windowManager.addListener(this);","windowManager.addListener(this);\n    eriProbe.start(_go);"),
    event("void onWindowResize() {","window.resize"),
    event("void onWindowMove() {","window.move"),
])
patch("views/pages/home_page.dart",[event("void initState() {","home.init")])
patch("controllers/home_controller.dart",[event("void onInit() {","homeController.init"),
      event("Future<void> refreshHistory({Future<void>? favoritesReady}) async {","home.history")])
patch("views/widgets/home/streaming_home.dart",[
    event("void initState() {","stream.init"),event("void dispose() {","stream.dispose"),
    event("Future<void> _syncProfile({bool refresh = false}) async {","home.profile"),
    ("_recommendation = _recommend(histories,", "eriProbe.hit('home.recommend');\n      _recommendation = _recommend(histories,"),
])
patch("views/pages/favorites_page.dart",[
    event("void initState() {","library.init"),event("void dispose() {","library.dispose"),
    event("void _loadFavorites() {","library.load"),
])
patch("views/pages/search/search_page.dart",[
    event("void initState() {","search.init"),event("void dispose() {","search.dispose"),
])
patch("controllers/search_controller.dart",[
    event("final hit=cacheable?_pageCache.read(source.runitme,query):null;", "search.lookup"),
    ("final batch = hit ??", "if (hit != null) eriProbe.hit('search.cacheHit');\n        final batch = hit ??"),
])
patch("views/widgets/shell/neon_background.dart",[
    event("void paint(Canvas canvas, Size s) {","background.paint"),
])
patch("views/widgets/cache_network_image.dart",[
    ("case LoadState.completed:\n            return state.completedWidget;",
     "case LoadState.completed:\n            eriProbe.hit('image.complete');\n            return state.completedWidget;"),
])

patch("views/pages/search/unified_catalog.dart",[
    ("final group = groups[index];","if (index == 0) eriProbe.gridBuilt();\n      final group = groups[index];"),
])
