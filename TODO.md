# TODO

- Verify a harmless mapped Shortcut and the General Settings hand-off for an unmapped command. Exercise `@hidden` with a fresh Finder Automation prompt and with no Finder windows. XCTest covers the mappings, permission-denied response, and no-window response.

## Security and privacy

- Define literal shell arguments for dynamic workflow values and protect any legacy raw shell expansion.
- Make persistent clipboard capture opt-in, keep sensitive output out of history, and make clear and permission handling durable.
- Isolate Git inspection and hosted tests, bound command output and conversion buffers, and shorten the lifetime of shell text.
- Remove unused release entitlements and redact private paths in logs. See the [security audit](docs/Security-Audit.md).
