// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../design/sheba_theme.dart';

/// Intents shared between desktop keyboard shortcuts and UI menus/buttons.
final class OpenCommandPaletteIntent extends Intent {
  const OpenCommandPaletteIntent();
}

final class NextTabIntent extends Intent {
  const NextTabIntent();
}

final class PreviousTabIntent extends Intent {
  const PreviousTabIntent();
}

final class CloseActiveTabIntent extends Intent {
  const CloseActiveTabIntent();
}

final class ReopenClosedTabIntent extends Intent {
  const ReopenClosedTabIntent();
}

final class SaveActiveDraftIntent extends Intent {
  const SaveActiveDraftIntent();
}

final class UndoWorkspaceEditIntent extends Intent {
  const UndoWorkspaceEditIntent();
}

final class RedoWorkspaceEditIntent extends Intent {
  const RedoWorkspaceEditIntent();
}

final class DismissOrFocusMainIntent extends Intent {
  const DismissOrFocusMainIntent();
}

final class CycleFocusRegionIntent extends Intent {
  const CycleFocusRegionIntent({this.reverse = false});

  final bool reverse;
}

/// Returns true when the current primary focus belongs to an [EditableText],
/// allowing native text undo/redo/copy/select-all to take precedence.
bool isEditableTextFocused() {
  final focus = FocusManager.instance.primaryFocus;
  final ctx = focus?.context;
  if (ctx == null) {
    return false;
  }
  if (ctx.widget is EditableText) {
    return true;
  }
  return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
}

/// Centralized desktop shortcut bindings (`04-UI-SPEC.md §3.1`).
const Map<ShortcutActivator, Intent> kShebaWorkspaceShortcuts =
    <ShortcutActivator, Intent>{
  SingleActivator(LogicalKeyboardKey.keyK, control: true):
      OpenCommandPaletteIntent(),
  SingleActivator(LogicalKeyboardKey.tab, control: true): NextTabIntent(),
  SingleActivator(LogicalKeyboardKey.tab, control: true, shift: true):
      PreviousTabIntent(),
  SingleActivator(LogicalKeyboardKey.keyW, control: true):
      CloseActiveTabIntent(),
  SingleActivator(LogicalKeyboardKey.keyT, control: true, shift: true):
      ReopenClosedTabIntent(),
  SingleActivator(LogicalKeyboardKey.keyS, control: true):
      SaveActiveDraftIntent(),
  SingleActivator(LogicalKeyboardKey.keyZ, control: true):
      UndoWorkspaceEditIntent(),
  SingleActivator(LogicalKeyboardKey.keyY, control: true):
      RedoWorkspaceEditIntent(),
  SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true):
      RedoWorkspaceEditIntent(),
  SingleActivator(LogicalKeyboardKey.escape): DismissOrFocusMainIntent(),
  SingleActivator(LogicalKeyboardKey.f6): CycleFocusRegionIntent(),
  SingleActivator(LogicalKeyboardKey.f6, shift: true):
      CycleFocusRegionIntent(reverse: true),
};

/// Single searchable entry shown in the `Ctrl+K` command/object palette.
final class ShebaCommandEntry {
  const ShebaCommandEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onExecute,
    this.shortcutHint,
  });

  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onExecute;
  final String? shortcutHint;
}

/// Opens the desktop `Ctrl+K` quick-command and object switcher modal,
/// restoring prior keyboard focus when closed.
Future<void> showShebaCommandPalette({
  required BuildContext context,
  required List<ShebaCommandEntry> entries,
}) async {
  final previousFocus = FocusManager.instance.primaryFocus;
  try {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => _ShebaCommandPaletteDialog(entries: entries),
    );
  } finally {
    if (previousFocus != null && previousFocus.canRequestFocus) {
      previousFocus.requestFocus();
    }
  }
}

final class _ShebaCommandPaletteDialog extends StatefulWidget {
  const _ShebaCommandPaletteDialog({required this.entries});

  final List<ShebaCommandEntry> entries;

  @override
  State<_ShebaCommandPaletteDialog> createState() =>
      _ShebaCommandPaletteDialogState();
}

final class _ShebaCommandPaletteDialogState
    extends State<_ShebaCommandPaletteDialog> {
  final TextEditingController _queryController = TextEditingController();
  int _highlightedIndex = 0;

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  List<ShebaCommandEntry> _filteredEntries() {
    final query = _queryController.text.trim().toLowerCase();
    if (query.isEmpty) {
      return widget.entries;
    }
    return [
      for (final entry in widget.entries)
        if (entry.title.toLowerCase().contains(query) ||
            entry.subtitle.toLowerCase().contains(query))
          entry,
    ];
  }

  void _runEntry(ShebaCommandEntry entry) {
    Navigator.of(context).pop();
    entry.onExecute();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.shebaColors;
    final filtered = _filteredEntries();
    if (_highlightedIndex >= filtered.length) {
      _highlightedIndex = filtered.isEmpty ? 0 : filtered.length - 1;
    }

    return Dialog(
      key: const Key('command_palette_dialog'),
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520, maxHeight: 420),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '搜索对象与命令',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const Key('command_palette_close'),
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Focus(
                onKeyEvent: (_, event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                      filtered.isNotEmpty) {
                    setState(() {
                      _highlightedIndex =
                          (_highlightedIndex + 1) % filtered.length;
                    });
                    return KeyEventResult.handled;
                  }
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                      filtered.isNotEmpty) {
                    setState(() {
                      _highlightedIndex =
                          (_highlightedIndex - 1 + filtered.length) %
                              filtered.length;
                    });
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextField(
                  key: const Key('command_palette_input'),
                  controller: _queryController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: '输入标签名、账号或命令…',
                    prefixIcon: Icon(Icons.search, size: 18),
                  ),
                  onChanged: (_) => setState(() => _highlightedIndex = 0),
                  onSubmitted: (_) {
                    if (filtered.isNotEmpty) {
                      _runEntry(filtered[_highlightedIndex]);
                    }
                  },
                ),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: filtered.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            '没有匹配的对象或命令',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: colors.edge),
                        itemBuilder: (context, index) {
                          final entry = filtered[index];
                          final selected = index == _highlightedIndex;
                          return ListTile(
                            key: Key('command_entry_${entry.id}'),
                            dense: true,
                            selected: selected,
                            selectedTileColor: colors.softAccent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            leading: Icon(
                              entry.icon,
                              size: 18,
                              color: selected ? colors.accentText : colors.dim,
                            ),
                            title: Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              entry.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            trailing: entry.shortcutHint == null
                                ? null
                                : Text(
                                    entry.shortcutHint!,
                                    style:
                                        Theme.of(context).textTheme.bodySmall,
                                  ),
                            onTap: () => _runEntry(entry),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
