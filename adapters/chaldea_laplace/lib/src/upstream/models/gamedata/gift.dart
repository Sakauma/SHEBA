// SPDX-License-Identifier: AGPL-3.0-only
// Synced verbatim from chaldea-center/chaldea@980ee5c7664f8707dce58c3dc35e417f298eb74d (models/gamedata/gift.dart)
// ignore_for_file: type=lint, unused_import, unused_element, unused_local_variable, dead_code
// ignore_for_file: avoid_types_as_parameter_names

import '_helper.dart';
import 'quest.dart';

part '../../generated/models/gamedata/gift.g.dart';

@JsonSerializable()
class MstGiftBase {
  int type;
  int objectId;
  int num;

  MstGiftBase({this.type = 0, this.objectId = 0, this.num = 0});

  Gift toGift() {
    return Gift(id: 0, type: GiftType.fromId(type), objectId: objectId, num: num);
  }

  factory MstGiftBase.fromJson(Map<String, dynamic> json) => _$MstGiftBaseFromJson(json);

  Map<String, dynamic> toJson() => _$MstGiftBaseToJson(this);
}
