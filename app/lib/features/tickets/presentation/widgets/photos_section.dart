import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/platform/photo_storage.dart';
import '../../application/ticket_media_controllers.dart';
import '../../data/media_repository.dart';
import '../../domain/ticket_photo.dart';

/// Photo evidence for an OT: capture from camera/gallery, see thumbnails, with
/// offline-first "sin enviar" badges on not-yet-uploaded shots.
class PhotosSection extends ConsumerWidget {
  const PhotosSection({super.key, required this.ticketId});

  final String ticketId;

  static const _kinds = <(String, String)>[
    ('antes', 'Antes'),
    ('despues', 'Después'),
    ('cierre', 'Cierre'),
    ('general', 'General'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final photosAsync = ref.watch(ticketPhotosControllerProvider(ticketId));
    final photos = photosAsync.valueOrNull ?? const <TicketPhoto>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Fotos (${photos.length})',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF020617))),
        const SizedBox(height: 8),
        Row(
          children: <Widget>[
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _capture(context, ref, ImageSource.camera),
                icon: const Icon(Icons.photo_camera_outlined),
                label: const Text('Cámara'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _capture(context, ref, ImageSource.gallery),
                icon: const Icon(Icons.photo_library_outlined),
                label: const Text('Galería'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (photos.isEmpty)
          const Text('Sin fotos todavía.', style: TextStyle(color: Color(0xFF334155), fontSize: 16))
        else
          SizedBox(
            height: 116,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: photos.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (context, i) => _Thumb(key: ValueKey(photos[i].localId ?? photos[i].serverId), photo: photos[i]),
            ),
          ),
      ],
    );
  }

  Future<void> _capture(BuildContext context, WidgetRef ref, ImageSource source) async {
    final picker = ImagePicker();
    final XFile? shot = await picker.pickImage(source: source, imageQuality: 75, maxWidth: 2000);
    if (shot == null) return;
    if (!context.mounted) return;

    final result = await _askKindAndCaption(context);
    if (result == null) return;

    await ref
        .read(ticketPhotosControllerProvider(ticketId).notifier)
        .addPhoto(sourcePath: shot.path, kind: result.kind, caption: result.caption);
  }

  Future<({String kind, String? caption})?> _askKindAndCaption(BuildContext context) async {
    String kind = 'general';
    final captionCtrl = TextEditingController();
    try {
      return await showModalBottomSheet<({String kind, String? caption})>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(
            left: 16, right: 16, top: 16,
            bottom: 16 + MediaQuery.of(ctx).viewInsets.bottom,
          ),
          child: StatefulBuilder(
            builder: (ctx, setState) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('Tipo de foto',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: _kinds
                      .map((k) => ChoiceChip(
                            label: Text(k.$2),
                            selected: kind == k.$1,
                            onSelected: (_) => setState(() => kind = k.$1),
                          ))
                      .toList(growable: false),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: captionCtrl,
                  decoration: const InputDecoration(hintText: 'Descripción (opcional)'),
                  textCapitalization: TextCapitalization.sentences,
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => Navigator.of(ctx).pop((
                      kind: kind,
                      caption: captionCtrl.text.trim().isEmpty ? null : captionCtrl.text.trim(),
                    )),
                    icon: const Icon(Icons.check),
                    label: const Text('Adjuntar'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    } finally {
      captionCtrl.dispose();
    }
  }
}

class _Thumb extends ConsumerWidget {
  const _Thumb({super.key, required this.photo});

  final TicketPhoto photo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Stack(
        children: <Widget>[
          SizedBox(width: 116, height: 116, child: _image(ref)),
          Positioned(
            left: 0,
            bottom: 0,
            right: 0,
            child: Container(
              color: Colors.black54,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Text(
                _kindLabel(photo.kind),
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          if (photo.pending)
            const Positioned(
              top: 4,
              right: 4,
              child: _PendingDot(),
            ),
        ],
      ),
    );
  }

  Widget _image(WidgetRef ref) {
    // Pending shots render from the local capture; synced ones stream from BFF.
    if (photo.pending && photo.localPath != null) {
      return localPhotoThumb(photo.localPath!);
    }
    if (photo.url != null) {
      final bytes = ref.watch(photoBytesProvider(photo.url!));
      return bytes.when(
        loading: () => const ColoredBox(
          color: Color(0xFFE2E8F0),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
        error: (_, __) => const ColoredBox(
          color: Color(0xFFE2E8F0),
          child: Icon(Icons.broken_image_outlined, color: Color(0xFF94A3B8)),
        ),
        data: (data) => Image.memory(data, fit: BoxFit.cover),
      );
    }
    return const ColoredBox(color: Color(0xFFE2E8F0), child: Icon(Icons.image_outlined));
  }

  static String _kindLabel(String kind) {
    switch (kind) {
      case 'antes':
        return 'Antes';
      case 'despues':
        return 'Después';
      case 'cierre':
        return 'Cierre';
      default:
        return 'General';
    }
  }
}

class _PendingDot extends StatelessWidget {
  const _PendingDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: const BoxDecoration(color: Color(0xFFF59E0B), shape: BoxShape.circle),
      child: const Icon(Icons.schedule, size: 12, color: Color(0xFF1C1400)),
    );
  }
}
