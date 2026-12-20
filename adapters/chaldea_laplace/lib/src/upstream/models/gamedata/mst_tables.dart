// SPDX-License-Identifier: AGPL-3.0-only
// Headless stub for unused daily-bonus master tables.
// ignore_for_file: type=lint

class UserPresentBoxEntity {
  final int createdAt;
  UserPresentBoxEntity({this.createdAt = 0});
  factory UserPresentBoxEntity.fromJson(Map<dynamic, dynamic> json) =>
      UserPresentBoxEntity(createdAt: (json['createdAt'] as num?)?.toInt() ?? 0);
}

class CampaignBonusData {
  CampaignBonusData();
  factory CampaignBonusData.fromJson(Map<dynamic, dynamic> json) => CampaignBonusData();
}
