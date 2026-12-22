import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iwara_flow/data/models/tag_entry.dart';
import 'package:iwara_flow/data/services/tag_dictionary_service.dart';
import 'package:iwara_flow/features/search/search_controller.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:provider/provider.dart';

class TagBrowserSheet extends StatefulWidget {
  const TagBrowserSheet({super.key});

  static Future<void> show(BuildContext context) async {
    final controller = context.read<IwaraSearchController>();
    FocusScope.of(context).unfocus();
    unawaited(controller.searchAllTags(''));
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const TagBrowserSheet(),
    );
    if (context.mounted && id != null) await controller.openTagExclusively(id);
  }

  @override
  State<TagBrowserSheet> createState() => _TagBrowserSheetState();
}

class _TagBrowserSheetState extends State<TagBrowserSheet> {
  Timer? _debounce;

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.read<IwaraSearchController>();
    final count = context.select<TagDictionaryService, int>(
      (dict) => dict.count,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: 0.92,
        child: SakuraGlassSurface(
          blur: 22,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: SafeArea(
            top: false,
            child: Column(
              children: [
                const SakuraSheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 4, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '完整标签库（共 $count+ 标签）',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                      const CloseButton(),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                  child: TextField(
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: '搜索中文、日文或英文标签',
                      prefixIcon: Icon(Icons.search_rounded),
                    ),
                    onChanged: (value) {
                      _debounce?.cancel();
                      _debounce = Timer(
                        const Duration(milliseconds: 220),
                        () => controller.searchAllTags(value),
                      );
                    },
                    onSubmitted: (value) {
                      _debounce?.cancel();
                      controller.searchAllTags(value);
                    },
                  ),
                ),
                Expanded(
                  child: TagResultsList(
                    onSelected: (id) => Navigator.pop(context, id),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class TagResultsList extends StatelessWidget {
  const TagResultsList({
    super.key,
    required this.onSelected,
    this.insets = EdgeInsets.zero,
  });
  final EdgeInsets insets;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<IwaraSearchController>();
    final items = controller.tagBrowserItems;
    return NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification.metrics.extentAfter < 280 &&
            controller.tagBrowserError == null) {
          controller.loadMoreAllTags();
        }
        return false;
      },
      child: ListView.builder(
        key: ValueKey(controller.tagBrowserQuery),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 16) + insets,
        itemCount: items.length + 1,
        itemBuilder: (context, index) {
          if (index < items.length) {
            final tag = items[index];
            return _TagRow(entry: tag, onTap: () => onSelected(tag.id));
          }
          if (controller.isTagBrowserLoading ||
              controller.isTagBrowserLoadingMore) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          if (controller.tagBrowserError != null) {
            return Column(
              children: [
                Text(controller.tagBrowserError!),
                TextButton(
                  onPressed: () => controller.tagBrowserHasMore
                      ? controller.loadMoreAllTags()
                      : controller.searchAllTags(controller.tagBrowserQuery),
                  child: const Text('重试'),
                ),
              ],
            );
          }
          if (controller.tagBrowserHasMore) {
            return TextButton(
              onPressed: controller.loadMoreAllTags,
              child: const Text('加载更多标签'),
            );
          }
          return items.isEmpty
              ? const Center(child: Text('未找到匹配的标签'))
              : const SizedBox.shrink();
        },
      ),
    );
  }
}

class _TagRow extends StatelessWidget {
  const _TagRow({required this.entry, required this.onTap});
  final TagEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final category = switch (entry.group.isEmpty ? entry.type : entry.group) {
      'character' => '角色',
      'source' || 'work' => '作品',
      'category' => '分类',
      'appearance' => '外观',
      'outfit' => '服饰',
      'genre' => '类型',
      'general' || 'other' => '通用',
      final group => group,
    };
    final accent = entry.sensitive ? colors.error : colors.onSecondaryContainer;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
      title: Text(
        entry.shortLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: entry.shortLabel == entry.id
          ? null
          : Text(entry.id, maxLines: 1, overflow: TextOverflow.ellipsis),
      leading: Icon(Icons.tag_rounded, color: colors.primary),
      trailing: Container(
        constraints: const BoxConstraints(maxWidth: 84),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(8),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          entry.sensitive ? '敏感' : category,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 11, color: accent),
        ),
      ),
      onTap: onTap,
    );
  }
}
