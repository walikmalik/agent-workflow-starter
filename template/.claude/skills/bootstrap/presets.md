# Stack presets (starting points: check them against the project before use)
`FILE_CHECK_CMD` gets the touched file as `$1`. Keep it under ~10 s; a slow check belongs in the gate.

| Stack | FILE_CHECK_RE | FILE_CHECK_CMD | FMT_CHECK_CMD | LINT_CMD | TEST_CMD | allow (prefixes) | ask |
|---|---|---|---|---|---|---|---|
| Rust | `\.rs$` | `rustfmt --edition 2021 "$1"; cargo check -q --message-format short` | `cargo fmt --all --check` | `cargo clippy --workspace --all-targets -q -- -D warnings` | `cargo test --workspace -q` | `cargo check`, `cargo test`, `cargo clippy`, `cargo fmt`, `cargo build`, `cargo run` | `cargo add`, `Cargo.toml` |
| Node/TS | `\.(ts\|tsx\|js\|jsx)$` | `npx --no-install prettier --write "$1" >/dev/null; npx --no-install eslint "$1"` | `npx --no-install prettier --check .` | `npx --no-install eslint . && npx --no-install tsc --noEmit` | `npm test --silent` | `npm test`, `npm run test`, `npm run build`, `npm run lint` | `npm install`, `package.json` |
| Python | `\.py$` | `ruff format -q "$1"; ruff check -q "$1"` | `ruff format --check .` | `ruff check . && mypy .` | `pytest -q` | `pytest`, `ruff`, `mypy` | `pip install`, `uv add`, `pyproject.toml` |
| Go | `\.go$` | `gofmt -w "$1"; go vet "./$(dirname "$1")"` (paths relative to the root) | `test -z "$(gofmt -l .)"` | `go vet ./...` | `go test ./...` | `go test`, `go build`, `go vet`, `gofmt` | `go get`, `go.mod` |
| .NET | `\.cs$` | (leave empty, the build is slow) | `dotnet format --verify-no-changes` | `dotnet build -warnaserror -v q` | `dotnet test -v q` | `dotnet build`, `dotnet test`, `dotnet format` | `dotnet add` |

Permission entries: `"Bash(npm test)"` for the bare command and `"Bash(npm test *)"` with arguments; both are needed.
The table escapes `|` as `\|`: write a plain `|` in `project.conf`.
Worktree lanes (gpt, claude2, …): tools that keep dependencies in the project directory (node_modules, .venv) need `LANE_SETUP_CMD`, e.g. `npm ci`. Large build output (Rust `target/`): `LANE_CLEAN_CMD='cargo clean -q'`.
