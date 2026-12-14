/// 난수 도우미 (legacy Math.random() 쓰임새를 그대로: 같은 난수 열 → 같은 결과).
library;

typedef Rnd = double Function();

/// Math.floor(Math.random() * n)
int rndInt(Rnd r, int n) => (r() * n).floor();

/// a + Math.floor(Math.random() * (b - a + 1))
int rndBetween(Rnd r, int a, int b) => a + (r() * (b - a + 1)).floor();

/// legacy shuffle (뒤에서부터 Fisher–Yates, j = floor(random * (i+1))) — 제자리.
List<T> legacyShuffle<T>(Rnd r, List<T> a) {
  for (var i = a.length - 1; i > 0; i--) {
    final j = (r() * (i + 1)).floor();
    final t = a[i];
    a[i] = a[j];
    a[j] = t;
  }
  return a;
}
