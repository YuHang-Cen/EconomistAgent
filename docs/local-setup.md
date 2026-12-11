# Local setup guide

For an overview of the framework and a walkthrough of the bundled demo, start with the [README quick start](../README.md#quick-start). This guide covers platform prerequisites, local development startup, model configuration, and troubleshooting.

## Preview the read-only static demo

From the repository root, build and serve the static files with Python 3.11 and Node.js 22 available.

```bash
npm --prefix frontend ci
npm --prefix frontend run build:demo
npm --prefix frontend run preview:demo
```

Open [http://localhost:4173/EconomistAgent/](http://localhost:4173/EconomistAgent/) and click **Start Exploration** to read *The AI Boom and the General Slump: An Effective-Demand Reading*. The Analysis sidebar gives you access to the other saved answers by Keynes, Hayek, and Friedman. The preview uses only the generated files in `frontend/dist-demo/`.

For GitHub Pages, select **GitHub Actions** as the publishing source in **Settings → Pages**, then run **Deploy static demo**. Verify the welcome screen and **Start Exploration** before linking the README preview to the published URL.

## Prerequisites

- Python 3.11 (which `uv` can install automatically)
- `uv`
- Node.js 20+ and npm
- GNU Make 4.0+

| Platform | Required tools for local development |
| --- | --- |
| Linux | GNU Make 4.0+, Bash, and curl |
| macOS | GNU Make 4.0+, Bash, and curl |
| Native Windows | GNU Make 4.0+ and Windows PowerShell |
| WSL | Linux versions of GNU Make 4.0+, Bash, curl, `uv`, Node.js, and npm |

On Ubuntu, install the shell tools with `sudo apt install make bash curl`. On macOS, install GNU Make with `brew install make` and use `gmake` in place of `make`, or prepend Homebrew GNU Make to your `PATH`:

```bash
export PATH="$(brew --prefix make)/libexec/gnubin:$PATH"
make --version
```

On native Windows, install a GNU Make 4.0+ distribution (for example, `choco install make --yes` with Chocolatey) and verify `make --version` in a new terminal. The `Makefile` uses Windows PowerShell with native Windows Make, and Bash with Linux Make inside WSL.

## Run locally

Run these commands from the repository root:

```bash
make install
make dev
```

`make install` creates missing `.env` files from `.env.example` and runs `uv sync` and `npm ci`. Running `make dev` also initializes missing environment files and installs frontend dependencies if `frontend/node_modules/` is absent, while preserving existing `.env` files.

To invoke Make from another directory, run `make -C /path/to/EconomistAgent <target>`. Set `UV`, `NODE`, or `NPM` if you need to point Make to a specific executable. Run `make help` to list available targets and the detected platform.

In development mode, the backend starts first and the frontend launches once the backend passes its health check. Both services run in the foreground with hot reload enabled:

- Local workbench: [http://127.0.0.1:3000](http://127.0.0.1:3000)
- Backend health check: [http://127.0.0.1:8000/health](http://127.0.0.1:8000/health)

Press `Ctrl+C` in the terminal to stop both services and their child processes cleanly.

## Configure the model

To generate new analyses or build methodology snapshots, set the model key in `backend/.env` and restart `make dev`:

```dotenv
DEEPSEEK_API_KEY=your_key_here
```

Leaving `DEEPSEEK_API_KEY` empty still allows local startup and full inspection of the bundled demo corpora, snapshots, and saved analyses. Requests that require model inference return `422 INVALID_ARGUMENT` when the key is empty. Keep the model key in `backend/.env` only; when using the built-in frontend, leave the separate backend `API_KEY` setting empty because the frontend does not send an `X-API-Key` header.

## Troubleshooting

- **A port is already in use.** Local development uses ports `3000` (frontend) and `8000` (backend). Stop the conflicting process before starting `make dev`.
- **Startup fails immediately.** Read the terminal output and verify the versions of GNU Make (4.0+), `uv`, Node.js (20+), and npm.
- **Environment edits have no effect.** Restart `make dev` after modifying `backend/.env`.
- **Interrupted jobs after a restart.** Runtime files and the SQLite database live in `backend/storage/` by default (bootstrapped from `backend/demo_storage/` on a fresh checkout). The backend runs one pipeline job at a time and marks any previously queued or running job as failed upon restart.

## Verify startup behavior

```bash
python -B tests/test_makefile.py
```

On macOS, run `MAKE_EXE=gmake python -B tests/test_makefile.py` if GNU Make is installed as `gmake`. The test suite exercises the `Makefile` in temporary directories with mock services.
