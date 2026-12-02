enum PlaygroundFixture {
  cleanBatch('Clean batch', [true, true, true]),
  mixedBatch('Mixed batch', [true, false, true]);

  const PlaygroundFixture(this.label, this.records);

  final String label;
  final List<bool> records;
}

String batchSummary(int accepted, int rejected) =>
    '$accepted accepted · $rejected rejected';
