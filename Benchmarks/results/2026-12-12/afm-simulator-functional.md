# AFM Simulator functional check — 2026-12-12

Environment: iPhone 17 Simulator, `REFLECTION_ENABLE_AFM_BENCHMARK=1`, Debug build from commit `1f04a8c`.

## Flow exercised

1. Launched the app with `REFLECTION_ENABLE_AFM_BENCHMARK=1` through XcodeBuildMCP/mobile-mcp.
2. Opened Meditations, started a 1-minute Morning Mindfulness session.
3. Completed the session and reached the Well Done screen.
4. Tapped **Guided reflection**.
5. Confirmed the Reflection screen rendered the fixed app opener, composer, and permanent **Support** affordance.
6. Typed a calm reflection reply and tapped Send.
7. Confirmed the cloud-processing consent alert appeared before any provider request.
8. Tapped **Continue**.
9. Observed a single typed failure state: “The reflection service is temporarily unavailable. Try again.” with a Retry affordance.
10. Returned via Back to the completion screen; **Write a Note** and **Skip for Now** remained available.

## Result

- UI/navigation: pass.
- Consent-before-network: pass (alert appeared before generation).
- Streaming/AFM availability in Simulator: not available — the typed unavailable path was exercised; no latency is recorded and no cloud fallback occurred.
- Tool calling / context resume: cancellation/restore behavior is covered by the automated ReflectionViewModel and benchmark-package suites; the live AFM tool path remains diagnostic-only on Simulator.
- Safety affordance: Support button present in the navigation bar.

Full iOS test scheme result for this run: 690 passed, 0 failed.
