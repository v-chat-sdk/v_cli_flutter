# Changelog

## 0.1.0-dev.1

- Initialized the workspace member and public package marker.
- Added portable P2.6 testing utilities: `VfTestRuntime` with explicit override helpers, `ControlledCompletion`, `TestClock`, and scope leak/failure assertions.
- Added behavior-neutral `VfNavigationConformanceSuite` and `VfNavigationConformanceReport` covering `VfRouter` portable operations and route-instance lifecycle ownership.
- Added bounded result assertions for declarative removal and repeated same-URI replacement, including typed return for the surviving caller.
- Added host-side HTTP conformance checks shared by the Dio and community transports.
