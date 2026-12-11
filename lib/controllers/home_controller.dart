import 'package:get/get.dart';
import 'package:jiruhub/models/index.dart';
import 'package:jiruhub/data/services/database_service.dart';

class HomePageController extends GetxController {
  final RxList<History> resents = <History>[].obs;
  final RxMap<ExtensionType, List<Favorite>> favorites =
      <ExtensionType, List<Favorite>>{}.obs;

  @override
  void onInit() {
    onRefresh();
    super.onInit();
  }

  int _historyGeneration=0,_favoritesGeneration=0;
  Future<void> refreshHistory() async {
    final generation=++_historyGeneration;
    final rows=await DatabaseService.getHistorysByType();
    if(!isClosed&&generation==_historyGeneration)resents.assignAll(rows);
  }

  Future<void> onRefresh() async {
    final generation=++_favoritesGeneration;
    // Keep the previous rows visible while independent local reads settle.
    final history=refreshHistory();
    final types=[ExtensionType.bangumi,ExtensionType.manga,ExtensionType.fikushon];
    final library=Future.wait(types.map((type)=>
      DatabaseService.getFavoritesByType(type:type,limit:20))).then((rows){
      if(!isClosed&&generation==_favoritesGeneration){
        favorites.assignAll({for(var i=0;i<types.length;i++)types[i]:rows[i]});
      }
    });
    await Future.wait([history,library]);
  }
}
