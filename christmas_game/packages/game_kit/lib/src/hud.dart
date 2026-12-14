/// 상단 HUD 값 (점수·남은 시간·글자). legacy ctx.hud({score,time,text}) 와 같다.
library;

class HudState {
  const HudState({this.score, this.time, this.text});
  final num? score;

  /// 남은 초 (표시할 때 올림).
  final double? time;
  final String? text;

  HudState merge({num? score, double? time, String? text}) =>
      HudState(score: score ?? this.score, time: time ?? this.time, text: text ?? this.text);

  String? get scoreLabel => score == null ? null : '점수 $score';
  String? get timeLabel => time == null ? null : '⏱ ${time! <= 0 ? 0 : time!.ceil()}';
}
