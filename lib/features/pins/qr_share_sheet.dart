import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/db/app_database.dart';
import '../../core/io/qr_pin_codec.dart';

/// Displays an offline QR code for 1 to 10 house pins and allows pasting/importing
/// a scanned `MYMAP1:...` QR payload directly into SQLite without internet.
class QrShareSheet extends StatefulWidget {
  const QrShareSheet({
    super.key,
    required this.db,
    required this.pinsToShare,
    this.initialImportMode = false,
  });

  final AppDatabase db;
  final List<HousePin> pinsToShare;
  final bool initialImportMode;

  static Future<int?> showShare(
    BuildContext context, {
    required AppDatabase db,
    required List<HousePin> pins,
  }) {
    return showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => QrShareSheet(db: db, pinsToShare: pins),
    );
  }

  static Future<int?> showImport(
    BuildContext context, {
    required AppDatabase db,
  }) {
    return showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => QrShareSheet(
        db: db,
        pinsToShare: const [],
        initialImportMode: true,
      ),
    );
  }

  @override
  State<QrShareSheet> createState() => _QrShareSheetState();
}

class _QrShareSheetState extends State<QrShareSheet> {
  late bool _importMode;
  late final String _encoded;
  final _importCtrl = TextEditingController();
  bool _importing = false;

  @override
  void initState() {
    super.initState();
    _importMode = widget.initialImportMode || widget.pinsToShare.isEmpty;
    _encoded = widget.pinsToShare.isEmpty ? '' : QrPinCodec.encodePins(widget.pinsToShare);
  }

  @override
  void dispose() {
    _importCtrl.dispose();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      setState(() => _importCtrl.text = data.text!.trim());
    }
  }

  Future<void> _importCode() async {
    final raw = _importCtrl.text.trim();
    if (!QrPinCodec.isMyMapQrPayload(raw)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('โค้ดไม่ถูกต้อง ต้องขึ้นต้นด้วย MYMAP1:')),
      );
      return;
    }
    setState(() => _importing = true);
    try {
      final count = await QrPinCodec.importPayloadIntoDb(widget.db, raw);
      if (!mounted) return;
      Navigator.of(context).pop(count);
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sharedCount = widget.pinsToShare.length.clamp(0, 10);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        MediaQuery.of(context).viewInsets.bottom + 16,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(Icons.qr_code_2, color: Colors.teal),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _importMode ? 'รับพิกัดจาก QR / โค้ดออฟไลน์' : 'แชร์พิกัดออฟไลน์ผ่าน QR Code',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                  ),
                ),
                if (widget.pinsToShare.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _importMode = !_importMode),
                    child: Text(_importMode ? 'ดู QR แชร์' : 'รับโค้ด'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (!_importMode && _encoded.isNotEmpty) ...[
              Text(
                sharedCount == 1
                    ? 'บ้านเลขที่ ${widget.pinsToShare.first.houseNo} (ให้เพื่อนสแกนด้วยกล้องแล้ววางหรือแชร์เข้า MyMap)'
                    : 'ชุดพิกัด $sharedCount หลัง (สแกนได้แม้ไม่มีอินเทอร์เน็ต)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.teal.shade100, width: 2),
                  ),
                  child: QrImageView(
                    data: _encoded,
                    version: QrVersions.auto,
                    size: 220,
                    gapless: true,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        await Clipboard.setData(ClipboardData(text: _encoded));
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('คัดลอกโค้ดพิกัดแล้ว')),
                        );
                      },
                      icon: const Icon(Icons.copy, size: 18),
                      label: const Text('คัดลอกโค้ด'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => SharePlus.instance.share(
                        ShareParams(
                          text: _encoded,
                          subject: 'พิกัด MyMap ($sharedCount หลัง)',
                        ),
                      ),
                      icon: const Icon(Icons.share, size: 18),
                      label: const Text('ส่งให้เพื่อน'),
                    ),
                  ),
                ],
              ),
            ] else ...[
              const Text(
                'สแกน QR ของเพื่อนด้วยกล้องมือถือ แล้วคัดลอกข้อความ (ขึ้นต้นด้วย MYMAP1:) มาวางด้านล่าง หรือกด "แชร์" มายังแอป MyMap ได้ทันที',
                style: TextStyle(fontSize: 12.5),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _importCtrl,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: 'โค้ดพิกัด MyMap (MYMAP1:...)',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    tooltip: 'วางจากคลิปบอร์ด',
                    onPressed: _pasteFromClipboard,
                    icon: const Icon(Icons.content_paste),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _importing ? null : _importCode,
                icon: _importing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.download_done),
                label: const Text('นำเข้าพิกัดลงเครื่อง'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
