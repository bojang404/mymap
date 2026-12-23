import 'package:flutter_test/flutter_test.dart';
import 'package:osm_pinmap_offline/core/routing/offline_road_router.dart';
import 'package:osm_pinmap_offline/features/map/map_hud_widgets.dart';

void main() {
  test('MapScaleBar computes clean metric labels and bounded bar widths', () {
    final street = MapScaleBar.computeScale(16.0, 16.0);
    expect(street.label.endsWith(' ม.'), isTrue);
    expect(street.widthPx, inInclusiveRange(36.0, 96.0));

    final province = MapScaleBar.computeScale(10.0, 16.0);
    expect(province.label.endsWith(' กม.'), isTrue);
    expect(province.widthPx, inInclusiveRange(36.0, 96.0));
  });

  test('OfflineRoadRouter.boundsCoverRoute filters irrelevant province packs before disk I/O', () {
    final kkBounds = OfflineRoadRouter.knownPackBounds['kk_province_roads.json.gz']!;
    final allBounds = OfflineRoadRouter.knownPackBounds['th_all_highways_roads.json.gz']!;

    // Intra-Khon Kaen (Phol -> Ban Phai) matches KK province pack
    expect(
      OfflineRoadRouter.boundsCoverRoute(kkBounds, 15.815, 102.600, 16.060, 102.730),
      isTrue,
    );
    // Chiang Mai -> Bangkok does NOT match KK province pack, but matches nationwide highways
    expect(
      OfflineRoadRouter.boundsCoverRoute(kkBounds, 18.788, 98.985, 13.756, 100.501),
      isFalse,
    );
    expect(
      OfflineRoadRouter.boundsCoverRoute(allBounds, 18.788, 98.985, 13.756, 100.501),
      isTrue,
    );
  });
}
