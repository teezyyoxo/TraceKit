# Upstream and attribution

TraceKit forks [Thermetery Boardview](https://github.com/Thermetery-Technology-LLC/thermetery-boardview), originally maintained by Thermetery Technology LLC and contributors. The TraceKit rebrand started from upstream commit [`26e49165130c099118e7bb67fd61ed61e5758c90`](https://github.com/Thermetery-Technology-LLC/thermetery-boardview/tree/26e49165130c099118e7bb67fd61ed61e5758c90), the merge of upstream PR #27. At inspection this commit was the head of both `main` and `chore/tracekit-rebrand` in the fork.

The original [project README](https://github.com/Thermetery-Technology-LLC/thermetery-boardview/blob/26e49165130c099118e7bb67fd61ed61e5758c90/README.md) covers upstream controls, desktop rendering tiers, and the experimental repair walker. The original [iOS guide](https://github.com/Thermetery-Technology-LLC/thermetery-boardview/blob/26e49165130c099118e7bb67fd61ed61e5758c90/ios/README.md) covers upstream sideloading. Use the [TraceKit build guide](BUILD.md) for this fork's iOS setup.

TraceKit has a separate iOS product, bundle identifier, resources, and local signing setup. The UIKit shell supplies its name and repository link to the shared renderer. The inherited Android and desktop apps retain their upstream identity. Preserve upstream author credits and notices when modifying their work. See [LICENSE](../LICENSE), [LICENSES](../LICENSES/), and [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

The `origin` remote points to the TraceKit fork and `upstream` points to Thermetery Boardview. Review new upstream commits before integrating them, preserve ancestry, and rerun the parser and iOS verification after a sync.

Before public binary distribution, review LGPL obligations for the precise packaging and linkage, including corresponding source, replacement or relinking, and any required installation information. Product name availability and any App Store export-compliance filing need their own review.
