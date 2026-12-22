import 'package:flutter/material.dart';
import 'package:iwara_flow/data/models/block_rule.dart';
import 'package:iwara_flow/data/services/blocklist_service.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:provider/provider.dart';

Future<void> showBlocklistSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const SakuraGlassSurface(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      child: BlocklistSheet(),
    ),
  );
}

class BlocklistSheet extends StatefulWidget {
  const BlocklistSheet({super.key});

  @override
  State<BlocklistSheet> createState() => _BlocklistSheetState();
}

class _BlocklistSheetState extends State<BlocklistSheet> {
  final TextEditingController _controller = TextEditingController();
  BlockRuleType _selectedType = BlockRuleType.keyword;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _addRule() async {
    final value = _controller.text.trim();
    if (value.isEmpty) return;
    final added = await context.read<BlocklistService>().addRule(
      _selectedType,
      value,
    );
    if (!mounted) return;
    if (added) {
      _controller.clear();
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('该屏蔽规则已存在')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocklist = context.watch<BlocklistService>();
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          const SakuraSheetHandle(),
          Row(
            children: <Widget>[
              Text(
                '内容屏蔽管理',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const Spacer(),
              Text(
                '共 ${blocklist.rules.length} 条',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<BlockRuleType>(
            segments: BlockRuleType.values
                .map(
                  (t) => ButtonSegment<BlockRuleType>(
                    value: t,
                    label: Text(t.label),
                  ),
                )
                .toList(),
            selected: <BlockRuleType>{_selectedType},
            onSelectionChanged: (selection) {
              setState(() => _selectedType = selection.first);
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _addRule(),
                  decoration: InputDecoration(
                    hintText: switch (_selectedType) {
                      BlockRuleType.keyword => '输入屏蔽标题/简介关键词',
                      BlockRuleType.tag => '输入屏蔽标签 ID（如 ai_generated）',
                      BlockRuleType.author => '输入屏蔽作者用户名或昵称',
                    },
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(onPressed: _addRule, child: const Text('添加')),
            ],
          ),
          const SizedBox(height: 14),
          Flexible(
            child: blocklist.rules.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        '暂无屏蔽规则，添加后将在发现与搜索列表中自动过滤',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : ListView.separated(
                    shrinkWrap: true,
                    itemCount: blocklist.rules.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final rule = blocklist.rules[index];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Chip(
                          label: Text(rule.type.label),
                          visualDensity: VisualDensity.compact,
                        ),
                        title: Text(rule.value),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => blocklist.removeRule(rule.id),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
