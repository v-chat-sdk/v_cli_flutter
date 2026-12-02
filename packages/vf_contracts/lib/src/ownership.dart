enum VfOwnership {
  /// VF disposes the result when its owner closes or delivery is cancelled.
  scope,

  /// VF owns cleanup until successful delivery transfers it to the caller.
  caller,

  /// The external owner always remains responsible for cleanup.
  external,
}
