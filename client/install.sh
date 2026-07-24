#!/bin/bash
# ----------------------------------------------------------------------------
# setup-cursor-goose.sh
# Sets up a local OpenAI-compatible API server for Cursor (or other IDEs)
# using Goose's model (via Ollama), and configures Cursor automatically.
# ----------------------------------------------------------------------------

set -e  # exit on error

# ===== CONFIGURATION =====
OLLAMA_MODEL="qwen3-coder:7b"          # change to your preferred model
BACKEND_PORT="${BACKEND_PORT:-3000}"
FRONTEND_PORT="${FRONTEND_PORT:-5173}"
PROJECT_DIR="${PROJECT_DIR:-$HOME/cursor-goose-gateway}"
CURSOR_MCP_CONFIG="$HOME/.cursor/mcp.json"

# ===== PREREQUISITES =====
echo "🔍 Checking prerequisites..."

# 1. Homebrew
if ! command -v brew &>/dev/null; then
    echo "❌ Homebrew not found. Installing..."
    /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
fi

# 2. Node.js & npm
if ! command -v node &>/dev/null; then
    echo "❌ Node.js not found. Installing via Homebrew..."
    brew install node
fi

# 3. Python (for the backend if we use Python, but we'll use Node.js)
# We'll use Node.js for both frontend and backend (Express + Vite).
# No Python needed, but we need npm.

# 4. Ollama
if ! command -v ollama &>/dev/null; then
    echo "❌ Ollama not found. Installing..."
    brew install ollama
fi

# 5. Ensure Ollama is running
if ! pgrep -x "ollama" > /dev/null; then
    echo "🚀 Starting Ollama..."
    ollama serve &
    sleep 3
fi

# 6. Pull the model if not present
if ! ollama list | grep -q "$OLLAMA_MODEL"; then
    echo "📦 Pulling model $OLLAMA_MODEL (this may take a few minutes)..."
    ollama pull "$OLLAMA_MODEL"
fi

# ===== SETUP PROJECT =====
echo "📁 Creating project directory: $PROJECT_DIR"
mkdir -p "$PROJECT_DIR"
cd "$PROJECT_DIR"

# ---- Backend (Express server) ----
mkdir -p backend
cat > backend/package.json <<'EOF'
{
  "name": "cursor-goose-gateway",
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "start": "node server.js",
    "dev": "nodemon server.js"
  },
  "dependencies": {
    "express": "^4.18.2",
    "cors": "^2.8.5",
    "dotenv": "^16.3.1"
  },
  "devDependencies": {
    "nodemon": "^3.0.1"
  }
}
EOF

cat > backend/server.js <<'EOF'
import express from 'express';
import cors from 'cors';
import dotenv from 'dotenv';

dotenv.config();

const app = express();
const PORT = process.env.PORT || 3000;

app.use(cors());
app.use(express.json());

// Health check
app.get('/health', (req, res) => res.json({ status: 'ok' }));

// Models list (required by some clients)
app.get('/v1/models', (req, res) => {
  res.json({
    object: 'list',
    data: [
      { id: process.env.OLLAMA_MODEL || 'qwen3-coder:7b', object: 'model', created: 1234567890, owned_by: 'you' }
    ]
  });
});

// Chat completions -> forward to Ollama
app.post('/v1/chat/completions', async (req, res) => {
  const { messages, model, stream = false } = req.body;
  const userMessage = messages[messages.length - 1]?.content || '';

  if (stream) {
    // Not implemented in this starter; fallback to non-stream.
    res.status(406).json({ error: 'Streaming not implemented in this starter' });
    return;
  }

  try {
    const ollamaRes = await fetch('http://127.0.0.1:11434/api/generate', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        model: process.env.OLLAMA_MODEL || 'qwen3-coder:7b',
        prompt: userMessage,
        stream: false
      })
    });
    const data = await ollamaRes.json();
    const reply = data.response || 'No response from Ollama.';

    res.json({
      id: 'chatcmpl-' + Date.now(),
      object: 'chat.completion',
      created: Math.floor(Date.now() / 1000),
      model: model || process.env.OLLAMA_MODEL || 'qwen3-coder:7b',
      choices: [
        {
          index: 0,
          message: { role: 'assistant', content: reply },
          finish_reason: 'stop'
        }
      ]
    });
  } catch (error) {
    console.error('Ollama error:', error);
    res.status(500).json({ error: 'Failed to contact Ollama. Make sure it is running.' });
  }
});

app.listen(PORT, () => {
  console.log(`🚀 Gateway running on http://127.0.0.1:${PORT}`);
  console.log(`   Endpoint: http://127.0.0.1:${PORT}/v1/chat/completions`);
});
EOF

# ---- Frontend (optional - Vite React test UI) ----
mkdir -p frontend
cat > frontend/package.json <<'EOF'
{
  "name": "cursor-goose-ui",
  "version": "1.0.0",
  "type": "module",
  "scripts": {
    "dev": "vite",
    "build": "vite build",
    "preview": "vite preview"
  },
  "dependencies": {
    "react": "^18.2.0",
    "react-dom": "^18.2.0",
    "axios": "^1.6.0"
  },
  "devDependencies": {
    "@vitejs/plugin-react": "^4.1.0",
    "vite": "^4.5.0"
  }
}
EOF

cat > frontend/vite.config.js <<'EOF'
import { defineConfig } from 'vite';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  server: {
    proxy: {
      '/api': {
        target: 'http://127.0.0.1:3000',
        changeOrigin: true,
        rewrite: (path) => path.replace(/^\/api/, '')
      }
    }
  }
});
EOF

cat > frontend/index.html <<'EOF'
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>Gateway Test UI</title>
</head>
<body>
  <div id="root"></div>
  <script type="module" src="/src/main.jsx"></script>
</body>
</html>
EOF

mkdir -p frontend/src
cat > frontend/src/main.jsx <<'EOF'
import React from 'react';
import ReactDOM from 'react-dom/client';
import App from './App';
import './index.css';

ReactDOM.createRoot(document.getElementById('root')).render(
  <React.StrictMode>
    <App />
  </React.StrictMode>
);
EOF

cat > frontend/src/index.css <<'EOF'
body { font-family: system-ui; margin: 2rem; background: #f7f7f7; }
EOF

cat > frontend/src/App.jsx <<'EOF'
import React, { useState } from 'react';
import axios from 'axios';

function App() {
  const [messages, setMessages] = useState([]);
  const [input, setInput] = useState('');
  const [loading, setLoading] = useState(false);

  const sendMessage = async () => {
    if (!input.trim()) return;
    const newMessages = [...messages, { role: 'user', content: input }];
    setMessages(newMessages);
    setInput('');
    setLoading(true);

    try {
      const response = await axios.post('/api/v1/chat/completions', {
        messages: newMessages,
        model: 'qwen3-coder:7b',
        stream: false
      });
      const reply = response.data.choices[0].message.content;
      setMessages([...newMessages, { role: 'assistant', content: reply }]);
    } catch (error) {
      console.error(error);
      setMessages([...newMessages, { role: 'assistant', content: '⚠️ Error.' }]);
    } finally {
      setLoading(false);
    }
  };

  return (
    <div>
      <h1>🧠 Gateway Test</h1>
      <div style={{ maxWidth: 600, margin: 'auto' }}>
        <div style={{ background: 'white', padding: 20, borderRadius: 8, minHeight: 300, marginBottom: 20 }}>
          {messages.map((msg, i) => (
            <div key={i} style={{ textAlign: msg.role === 'user' ? 'right' : 'left' }}>
              <strong>{msg.role === 'user' ? 'You' : 'AI'}:</strong> {msg.content}
            </div>
          ))}
          {loading && <div>AI is thinking...</div>}
        </div>
        <div style={{ display: 'flex', gap: 10 }}>
          <input
            type="text"
            value={input}
            onChange={(e) => setInput(e.target.value)}
            onKeyDown={(e) => e.key === 'Enter' && sendMessage()}
            placeholder="Ask something..."
            style={{ flex: 1, padding: 8 }}
          />
          <button onClick={sendMessage} disabled={loading}>Send</button>
        </div>
      </div>
    </div>
  );
}

export default App;
EOF

# ---- Install dependencies ----
echo "📦 Installing backend dependencies..."
(cd backend && npm install)

echo "📦 Installing frontend dependencies..."
(cd frontend && npm install)

# ---- Create a launcher script (for tmux / screen users) ----
cat > start-gateway.sh <<'EOF'
#!/bin/bash
# Start both servers in the background
cd "$(dirname "$0")"

# Start backend
(cd backend && npm run dev) &
BACKEND_PID=$!

# Start frontend (optional)
(cd frontend && npm run dev) &
FRONTEND_PID=$!

echo "✅ Gateway started."
echo "   Backend: http://127.0.0.1:3000"
echo "   Frontend: http://127.0.0.1:5173"
echo "   Press Ctrl+C to stop both."

# Wait for both
wait $BACKEND_PID $FRONTEND_PID
EOF

chmod +x start-gateway.sh

# ===== CONFIGURE CURSOR =====
echo "🔧 Configuring Cursor..."

# Ensure the .cursor directory exists
mkdir -p "$(dirname "$CURSOR_MCP_CONFIG")"

# Write the MCP server config for Cursor
cat > "$CURSOR_MCP_CONFIG" <<EOF
{
  "mcpServers": {
    "goose-gateway": {
      "command": "node",
      "args": ["$PROJECT_DIR/backend/server.js"],
      "env": {
        "PORT": "$BACKEND_PORT",
        "OLLAMA_MODEL": "$OLLAMA_MODEL"
      }
    }
  }
}
EOF

echo "✅ Cursor MCP config written to $CURSOR_MCP_CONFIG"

# ===== FINAL INSTRUCTIONS =====
echo ""
echo "🎉 Setup complete!"
echo "================================================================"
echo "To start the gateway:"
echo "  cd $PROJECT_DIR && ./start-gateway.sh"
echo ""
echo "To test in your browser, open: http://127.0.0.1:5173"
echo ""
echo "To use it in Cursor:"
echo "  1. Open Cursor"
echo "  2. Go to Settings -> Extensions -> MCP Servers"
echo "  3. You should see 'goose-gateway' listed."
echo "  4. If not, restart Cursor."
echo ""
echo "Alternatively, add this to your Cursor's global MCP config"
echo "  (already done at $CURSOR_MCP_CONFIG)"
echo ""
echo "Now you can use the model '$OLLAMA_MODEL' from within Cursor."
echo "================================================================"
