import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../local/repositories/local_trash_repository.dart';
import '../../sync/remote_trash_notice.dart';
import '../theme/app_tokens.dart';
import 'trash_screen.dart';

final remoteTrashNoticeStoreProvider = Provider<RemoteTrashNoticeStore>(
  (ref) => RemoteTrashNoticeStore(),
);

/// The artworks of this device another member put in the trash, until the
/// parent has seen them. Null when there is nothing to say.
final remoteTrashNoticeProvider = StreamProvider<RemoteTrashNotice?>((
  ref,
) async* {
  final store = ref.watch(remoteTrashNoticeStoreProvider);
  yield await store.read();
  await for (final _ in RemoteTrashNoticeStore.changes) {
    yield await store.read();
  }
});

/// Warns that another member of the family put artworks of this device in
/// the trash, and until when their original can be saved.
class RemoteTrashBanner extends ConsumerWidget {
  const RemoteTrashBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notice = ref.watch(remoteTrashNoticeProvider).value;
    if (notice == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final store = ref.read(remoteTrashNoticeStoreProvider);
    final until = notice.since.toLocal().add(LocalTrashRepository.retention);
    return Container(
      key: const ValueKey('remote-trash-banner'),
      margin: const EdgeInsets.only(bottom: AppSpacing.s3),
      padding: const EdgeInsets.all(AppSpacing.s4),
      decoration: BoxDecoration(
        color: AppColors.warningSurface,
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.delete_outline,
                size: 20,
                color: AppColors.warning,
              ),
              const SizedBox(width: AppSpacing.s2),
              Expanded(
                child: Text(
                  l10n.remoteTrashNoticeBody(notice.count, until),
                  style: AppTypography.body.copyWith(color: AppColors.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.s2),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: AppSpacing.s2,
            children: [
              TextButton(
                onPressed: store.clear,
                child: Text(l10n.commonUnderstood),
              ),
              TextButton(
                onPressed: () async {
                  await store.clear();
                  if (!context.mounted) return;
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const TrashScreen(),
                    ),
                  );
                },
                child: Text(l10n.remoteTrashNoticeOpenTrash),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
