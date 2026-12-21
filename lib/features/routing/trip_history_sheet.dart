import 'package:flutter/material.dart';

import '../../core/db/app_database.dart';
import '../../core/io/pdf_report_service.dart';
import '../../core/routing/trip_log_service.dart';

/// Displays recorded field-trip tracks with mileage summary and 1-tap GPX export.
class TripHistorySheet extends StatelessWidget {
  const TripHistorySheet({super.key, required this.db});

  final AppDatabase db;

  static Future<void> show(BuildContext context, {required AppDatabase db}) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => TripHistorySheet(db: db),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.72,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                const Icon(Icons.route, color: Colors.teal),
                const SizedBox(width: 8),
                Text(
                  'ประวัติเส้นทางลงพื้นที่ (Trip Log)',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: StreamBuilder<List<TripLog>>(
              stream: db.watchTripLogs(),
              builder: (context, snapshot) {
                final trips = snapshot.data ?? const <TripLog>[];
                if (trips.isEmpty) {
                  return const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'ยังไม่มีประวัติเส้นทาง\nกดปุ่ม "บันทึกทาง" บนหน้าแผนที่เพื่อเริ่มบันทึกเส้นทางขับรถลงพื้นที่',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                final totalKm = trips.fold<double>(0.0, (s, t) => s + t.distanceKm);
                return Column(
                  children: [
                    Container(
                      width: double.infinity,
                      color: Colors.teal.shade50,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      child: Text(
                        'บันทึกไว้ ${trips.length} ทริป  •  ระยะทางรวม ${totalKm.toStringAsFixed(1)} กม.',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: Colors.teal.shade900,
                          fontSize: 13,
                        ),
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        itemCount: trips.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (ctx, i) {
                          final trip = trips[i];
                          final pts = TripLogService.decodePoints(trip.pointsJson).length;
                          final dateStr = PdfReportService.formatThaiBuddhistDate(trip.startedAt);
                          return ListTile(
                            leading: CircleAvatar(
                              backgroundColor: Colors.teal.shade50,
                              child: Icon(Icons.timeline, color: Colors.teal.shade700),
                            ),
                            title: Text(
                              trip.title,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                            ),
                            subtitle: Text(
                              'วันที่ $dateStr • ${trip.distanceKm.toStringAsFixed(2)} กม. • ${trip.durationMinutes} นาที • $pts จุด'
                              '${trip.assignee.isNotEmpty ? ' • ${trip.assignee}' : ''}',
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'ส่งออก GPX',
                                  icon: const Icon(Icons.share, color: Colors.teal),
                                  onPressed: () => TripLogService.shareTripAsGpx(trip),
                                ),
                                IconButton(
                                  tooltip: 'ลบ',
                                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                  onPressed: () => db.deleteTripLog(trip.id),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
