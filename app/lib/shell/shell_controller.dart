// SPDX-License-Identifier: AGPL-3.0-only

import 'package:flutter/foundation.dart';
import 'package:sheba_contracts/sheba_contracts.dart';

/// Top-level sections currently implemented in the desktop shell.
enum ShellRoute {
  workspace,
  accounts,
}

/// Single ChangeNotifier state & routing controller for the desktop shell.
final class ShellController extends ChangeNotifier {
  ShellController({
    required this._accountSummaries,
    required this._preferences,
    this._startupError,
  }) {
    if (_startupError == null) {
      _loadInitialState();
    }
  }

  final AccountSummaryPort _accountSummaries;
  final AppPreferencesPort _preferences;
  final ShebaError? _startupError;

  ShellRoute _route = ShellRoute.workspace;
  ThemePreference _themePreference = ThemePreference.system;
  List<AccountSummary> _accounts = const [];
  AccountKey? _activeAccountKey;

  ShellRoute get route => _route;
  ThemePreference get themePreference => _themePreference;
  List<AccountSummary> get accounts => _accounts;
  AccountKey? get activeAccountKey => _activeAccountKey;
  ShebaError? get startupError => _startupError;

  AccountSummary? get activeAccount {
    final key = _activeAccountKey;
    if (key == null) {
      return null;
    }
    for (final account in _accounts) {
      if (account.accountKey == key) {
        return account;
      }
    }
    return null;
  }

  bool get hasAccounts => _accounts.isNotEmpty;

  void _loadInitialState() {
    _themePreference = _preferences.loadThemePreference();
    _accounts = List<AccountSummary>.unmodifiable(
      _accountSummaries.listAccounts(),
    );
    final savedKey = _accountSummaries.loadActiveAccountKey();
    if (savedKey != null && _accounts.any((a) => a.accountKey == savedKey)) {
      _activeAccountKey = savedKey;
    } else {
      _activeAccountKey = _accounts.isEmpty ? null : _accounts.first.accountKey;
    }
  }

  void selectRoute(ShellRoute next) {
    if (_route == next) {
      return;
    }
    _route = next;
    notifyListeners();
  }

  void setThemePreference(ThemePreference preference) {
    if (_themePreference == preference) {
      return;
    }
    _themePreference = preference;
    if (_startupError == null) {
      _preferences.saveThemePreference(preference);
    }
    notifyListeners();
  }

  void toggleBrightness({required bool currentlyDark}) {
    setThemePreference(
      currentlyDark ? ThemePreference.light : ThemePreference.dark,
    );
  }

  void selectAccount(AccountKey? accountKey) {
    if (_activeAccountKey == accountKey) {
      return;
    }
    if (accountKey != null &&
        !_accounts.any((account) => account.accountKey == accountKey)) {
      return;
    }
    _activeAccountKey = accountKey;
    if (_startupError == null) {
      _accountSummaries.saveActiveAccountKey(accountKey);
    }
    notifyListeners();
  }

  void refreshAccounts() {
    if (_startupError != null) {
      return;
    }
    _accounts = List<AccountSummary>.unmodifiable(
      _accountSummaries.listAccounts(),
    );
    if (_activeAccountKey != null &&
        !_accounts.any((a) => a.accountKey == _activeAccountKey)) {
      _activeAccountKey = _accounts.isEmpty ? null : _accounts.first.accountKey;
    }
    notifyListeners();
  }
}
