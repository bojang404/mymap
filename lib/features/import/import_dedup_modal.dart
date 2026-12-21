import 'package:flutter/material.dart';

import '../../core/io/pin_import_service.dart';

/// Modal bottom sheet allowing field users to review KMZ/CSV/KML import counts
/// and resolve potential duplicates before writing to Drift.
class ImportDedupModal extends StatefulWidget {
  const ImportDedupModal({
    super.key,
    required this.analysis,
    required this.importService,
  });

  final ImportAnalysis analysis;
  final PinImportService importService;

  static Future<ImportApplyResult?> show(
    BuildContext context, {
    required ImportAnalysis analysis,
    required PinImportService importService,
  }) {
    return showModalBottomSheet<ImportApplyResult>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ImportDedupModal(
        analysis: analysis,
        importService: importService,
      ),
    );
  }

  @override
  State<ImportDedupModal> createState() => _ImportDedupModalState();
}

class _ImportDedupModalState extends State<ImportDedupModal> {
  late final Map<int, DuplicateResolution> _resolutions;
  bool _applying = false;

  @override
  void initState() {
    super.initState();
    _resolutions = {
      for (final d in widget.analysis.duplicates) d.index: DuplicateResolution.skip,
    };
  }

  void _setAll(DuplicateResolution choice) {
    setState(() {
      for (final d in widget.analysis.duplicates) {
        _resolutions[d.index] = choice;
      }
    });
  }

  Future<void> _confirmImport() async {
    setState(() => _applying = true);
    try {
      final result = await widget.importService.applyImport(
        widget.analysis,
        _resolutions,
      );
      if (mounted) Navigator.of(context).pop(result);
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final analysis = widget.analysis;
    final theme = Theme.of(context);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.78,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      builder: (context, scrollController) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.colorScheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text('ตรวจสอบก่อนนำเข้า: ${analysis.fileName}', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  Chip(label: Text('หมุดใหม่: ${analysis.newPins.length}')),
                  Chip(
                    label: Text('อาจซ้ำ: ${analysis.duplicates.length}'),
                    backgroundColor: analysis.duplicates.isNotEmpty
                        ? theme.colorScheme.errorContainer
                        : null,
                  ),
                  if (analysis.skippedInvalidCoords > 0)
                    Chip(label: Text('ข้ามพิกัดว่าง/ไม่ถูกต้อง: ${analysis.skippedInvalidCoords}')),
                ],
              ),
              if (analysis.duplicates.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('ข้ามซ้ำทั้งหมด'),
                      onPressed: () => _setAll(DuplicateResolution.skip),
                    ),
                    ActionChip(
                      label: const Text('อัปเดตทับทั้งหมด'),
                      onPressed: () => _setAll(DuplicateResolution.overwrite),
                    ),
                    ActionChip(
                      label: const Text('นำเข้าเป็นหมุดใหม่ทั้งหมด'),
                      onPressed: () => _setAll(DuplicateResolution.importAsNew),
                    ),
                  ],
                ),
                const Divider(height: 20),
                Expanded(
                  child: ListView.separated(
                    controller: scrollController,
                    itemCount: analysis.duplicates.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, idx) {
                      final dup = analysis.duplicates[idx];
                      final selected = _resolutions[dup.index] ?? DuplicateResolution.skip;
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ใหม่: บ้านเลขที่ ${dup.incoming.houseNo}'
                              '${dup.incoming.moo.isNotEmpty ? ' ม.${dup.incoming.moo}' : ''}',
                              style: theme.textTheme.titleSmall,
                            ),
                            Text(
                              'เดิมในเครื่อง: บ้านเลขที่ ${dup.existing.houseNo}'
                              '${dup.existing.moo.isNotEmpty ? ' ม.${dup.existing.moo}' : ''} '
                              '· ${dup.reason} (ห่าง ${dup.distanceMeters.toStringAsFixed(1)} ม.)',
                              style: theme.textTheme.bodySmall,
                            ),
                            const SizedBox(height: 6),
                            SegmentedButton<DuplicateResolution>(
                              showSelectedIcon: false,
                              segments: const [
                                ButtonSegment(value: DuplicateResolution.skip, label: Text('ข้าม')),
                                ButtonSegment(value: DuplicateResolution.overwrite, label: Text('ทับเดิม')),
                                ButtonSegment(value: DuplicateResolution.importAsNew, label: Text('เพิ่มใหม่')),
                              ],
                              selected: {selected},
                              onSelectionChanged: (s) {
                                setState(() => _resolutions[dup.index] = s.first);
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ] else
                const Expanded(
                  child: Center(
                    child: Text('ไม่พบข้อมูลซ้ำกับหมุดที่มีอยู่ในเครื่อง พร้อมนำเข้าทันที'),
                  ),
                ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _applying ? null : () => Navigator.of(context).pop(),
                      child: const Text('ยกเลิก'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _applying || analysis.totalValid == 0 ? null : _confirmImport,
                      child: _applying
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('ยืนยันการนำเข้า'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
