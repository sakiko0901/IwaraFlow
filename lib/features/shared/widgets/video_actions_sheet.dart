import 'package:flutter/material.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/data/models/block_rule.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/blocklist_service.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

void showVideoActionsSheet(
  BuildContext context,
  VideoItem video,
  IwaraSite site, {
  required VoidCallback onComments,
  VoidCallback? onViewAuthor,
}) {
  final author = video.user;
  final canViewAuthor =
      onViewAuthor != null && author != null && author.id.trim().isNotEmpty;

  showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    builder: (ctx) => SakuraGlassSurface(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          children: <Widget>[
            const SakuraSheetHandle(),
            ListTile(
              leading: const Icon(Icons.comment_outlined),
              title: Text(
                video.numComments > 0 ? '查看评论 (${video.numComments})' : '查看评论',
              ),
              onTap: () {
                Navigator.of(ctx).pop();
                onComments();
              },
            ),
            if (canViewAuthor)
              ListTile(
                leading: const Icon(Icons.person_search_rounded),
                title: Text(
                  '查看作者全部作品：${author.displayName}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onViewAuthor();
                },
              ),
            if (video.user != null)
              ListTile(
                leading: const Icon(Icons.block_rounded),
                title: Text('屏蔽作者：${video.user!.displayName}'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final author = video.user!;
                  final value = author.username.trim().isNotEmpty
                      ? author.username.trim()
                      : author.displayName;
                  if (value.isEmpty) return;
                  await context.read<BlocklistService>().addRule(
                    BlockRuleType.author,
                    value,
                  );
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(
                    context,
                  ).showSnackBar(SnackBar(content: Text('已屏蔽作者：$value')));
                },
              ),
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: const Text('原站打开'),
              onTap: () async {
                Navigator.of(ctx).pop();
                final uri = Uri.tryParse('${site.baseUrl}/video/${video.id}');
                if (uri != null) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
              },
            ),
          ],
        ),
      ),
    ),
  );
}
