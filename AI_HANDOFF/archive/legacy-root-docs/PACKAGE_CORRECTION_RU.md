# Package correction

This archive fixes the earlier standalone Part 1 ZIP layout: `AI_HANDOFF/` is now at the ZIP root, so the documented `unzip -d PROJECT_SOURCE` command places files at the expected paths. The current Part 1 patcher also repairs a previously applied stale lifecycle stop method with a timestamped backup before reporting `ALREADY_APPLIED`.

The matching Part 1 overlay is also included in the Part 2 package. If applying both halves, use the Part 2 ZIP; it contains the same corrected Part 1 overlay plus the EIS input overlay.
