# The logos of the agents

The app shows a logo for one purpose: to say which agent runs in a session. Each one belongs to its maker, is not covered by this project's MIT licence, and says nothing about a connection to this project. If a maker wants a logo gone, open an issue: that agent gets a badge with letters instead.

The files are the makers' own. None is redrawn or recoloured. "Drawn at 144 px" means the file was only made smaller, or its vector form turned into a picture because iOS cannot draw its effects. Fetched on 29 December 2026.

| Agent | Program | File |
| --- | --- | --- |
| Claude Code | `claude` | Claude Spark, from Anthropic's press kit |
| Codex, ChatGPT | `codex`, `chatgpt` | Blossom, black and white, from openai.com/brand |
| Antigravity | `agy` | symbol in full colour, from antigravity.google/press, drawn at 144 px |
| Gemini CLI | `gemini` | icon from github.com/google-gemini/gemini-cli, drawn at 144 px |
| GitHub Copilot CLI | `copilot` | `copilot-24` from github.com/primer/octicons, in the colour of the text, as that set is meant to be used |
| Cursor | `cursor-agent` | dark and light icon from cursor.com |
| OpenCode | `opencode` | light and dark square logo from opencode.ai/brand |
| Amp | `amp` | icon from ampcode.com, drawn at 144 px |
| Droid | `droid` | icon from factory.com |
| Goose | `goose` | app icon from github.com/aaif-goose/goose, drawn at 144 px |
| Kiro | `kiro-cli` | icon from kiro.dev, drawn at 144 px |
| Mistral Vibe | `vibe` | icon from mistral.ai |
| Qwen Code | `qwen` | logo from github.com/QwenLM/qwen-code |
| Cline | `cline` | icon from github.com/cline/cline, drawn at 144 px |
| Crush | `crush` | icon from github.com/charmbracelet/crush, drawn at 144 px |
| Aider | `aider` | icon from github.com/Aider-AI/aider |
| Grok, Kimi, Auggie, Junie, OpenHands | `grok`, `kimi`, `auggie`, `junie`, `openhands` | none: a badge with letters, made by the app |

## Adding one

Add a case and its program's name to `AgentBrand.swift`, and give it either letters there or a file in `App/Assets.xcassets/Agents` and a line in `AgentLogo` (`Theme.swift`). Use the maker's file as it is. A changed copy of a logo is worse than none: use letters.

An agent that is a Node or Python script is found by the script's name. The Mac looks at the program of each terminal's foreground and its script, and sends the app only the pane's id and the agent's name, not the command line.
