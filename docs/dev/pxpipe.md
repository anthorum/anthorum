# pxpipe (optional token-cost proxy)
`pxpipe-proxy` renders bulky context to images to cut token cost (~59-70% on dense workloads). It is a proxy, **not** a Claude Code skill, and can only be used at session launch:
```bash
npx pxpipe-proxy                                   # starts proxy on 127.0.0.1:47821
ANTHROPIC_BASE_URL=http://127.0.0.1:47821 claude   # in a new terminal
```
Caveat: imaging is lossy, so byte-exact recall of long hex/IDs/secrets is imperfect. Keep those as text. Metrics log to `~/.pxpipe/events.jsonl`.
