# APP-MANIFEST.md - Sovereign PRM

| Field | Value |
| --- | --- |
| App | Sovereign PRM |
| Repository | `madden-hq/sovereign-prm` |
| Local Checkout | `$HOME/github/sovereign-prm` |
| Engine Address | `http://127.0.0.1:8718` |
| LaunchAgent | `com.madden.sovereign-prm.web` |
| Runtime Entrypoint | `$HOME/.foundry-state/prm-live/serve.py` |
| Integration | Embedded in Mission Control (`:8765`) Relationships workspace |
| Stack | React 19, TypeScript, Vite, shadcn-admin-kit, Supabase |
| Verification | `make test`, `make typecheck`, `make lint`, `make build` |
