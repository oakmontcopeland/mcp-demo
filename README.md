# MCP App Demo

Small Model Context Protocol server that renders an interactive HTML app in chat.

## Features

- `show_demo_app` tool
- `ui://mcp-app-demo/main` resource
- Stdio transport via MCP SDK

## Run

```bash
npm install
npm start
```

The server logs to stderr and exposes MCP tools/resources over stdio.
