<!-- markdownlint-disable first-line-h1 -->
[![Test](https://github.com/yukihiko-shinoda/dockerfile-claude-code-python-development/actions/workflows/test.yml/badge.svg)](https://github.com/yukihiko-shinoda/dockerfile-claude-code-python-development/actions/workflows/test.yml)
[![Docker Image Size (latest semver)](https://img.shields.io/docker/image-size/futureys/claude-code-python-development)](https://hub.docker.com/r/futureys/claude-code-python-development/dockerfile)
[![Dependabot](https://flat.badgen.net/github/dependabot/yukihiko-shinoda/dockerfile-claude-code-python-development?icon=dependabot)](https://github.com/yukihiko-shinoda/dockerfile-claude-code-python-development/security/dependabot)

# Quick reference

- **Reference materials**:
  - [Claude Code overview - Anthropic](https://docs.anthropic.com/en/docs/claude-code/overview)

<!-- markdownlint-disable no-trailing-punctuation -->
# What is Claude Code for Python development?
<!-- markdownlint-enable no-trailing-punctuation -->

This is Claude Code for Python development.

This repository builds the following images from a single `Dockerfile`, switching only the base image:

| Image | Base image |
| --- | --- |
| [futureys/claude-code-python-development](https://hub.docker.com/r/futureys/claude-code-python-development) | [ghcr.io/astral-sh/uv](https://github.com/astral-sh/uv/pkgs/container/uv) (Debian) |
| [futureys/claude-code-playwright-python](https://hub.docker.com/r/futureys/claude-code-playwright-python) | [mcr.microsoft.com/playwright/python](https://mcr.microsoft.com/en-us/artifact/mar/playwright/python/tags) (Ubuntu) |

The Playwright image delegates installing browsers and their OS dependencies to the official Playwright image. Every other tool (Claude Code, uv, GitHub CLI, git-secrets, Betterleaks, git-push-guard, gcloud, gws) and its version is shared by both images through `compose.yaml`.

# Protect your default branch from `git push` by Claude Code

The managed settings in these images no longer ask you to confirm every `git push`. Claude Code can therefore push to
your default branch without asking you, and auto mode does not stop it either. To block this, add a [ruleset] to the
repository on GitHub.

Instead of the confirmation, [git-push-guard] checks each push:

| Push | Example | Result |
| --- | --- | --- |
| Dangerous | `git push --force`, `git push --delete origin topic` | Denied |
| Unclear until the shell runs it | `git push $OPTION` | Asks you |
| Any other | `git push origin topic`, `git push origin main` | Not asked by the managed settings |

To keep confirming every push, add `Bash(git push*)` to `permissions.ask` in your own `~/.claude/settings.json`. If the
rule is already there, remove it to stop the confirmation.

[ruleset]: https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/about-rulesets
[git-push-guard]: https://github.com/yukihiko-shinoda/git-push-guard

# Let Claude Code use GitHub as a GitHub App

With a personal access token, Claude Code acts as you, so a ruleset cannot tell it from you. With a GitHub App, it acts as
the App. `github-app-token-refresher` in this image issues a new token of the App every 30 minutes.

The token has the repository permissions of the App. Without the permissions for an operation, the token is still issued,
but the operation fails. For general development, grant all of the following permissions:

| Repository permission | Access | Needed to |
| --- | --- | --- |
| Contents | Read and write | Clone, fetch, and push |
| Pull requests | Read and write | Create and update pull requests |

To push changes to files in `.github/workflows`, the App also needs write access to Workflows. Grant it only if necessary,
since a workflow that Claude Code pushes can use the Actions secrets of the repository.

If you change the permissions after installing the App, approve the change in the settings of the installation as well.

Run `github-app-token-refresher` in a container of its own, so that Claude Code can read the token, which expires after
1 hour, but not the private key:

```yaml
services:
  github-app-token-refresher:
    image: futureys/claude-code-python-development:latest
    entrypoint: [github-app-token-refresher]
    environment:
      GITHUB_APP_CLIENT_ID: ${GITHUB_APP_CLIENT_ID}
      GITHUB_APP_OWNER: your-account
      # Only the repositories to work on, separated by spaces. The App must be installed on all of them.
      GITHUB_APP_REPOSITORIES: repository-a repository-b
    secrets:
      - github_app_private_key
    volumes:
      - github-agent-token:/opt/github-agent-token
    restart: unless-stopped
  claude-code:
    image: futureys/claude-code-python-development:latest
    volumes:
      - github-agent-token:/opt/github-agent-token:ro
volumes:
  github-agent-token:
secrets:
  github_app_private_key:
    # Keep this file outside every folder that is mounted into the container of Claude Code.
    # After you replace this file, restart github-app-token-refresher. Otherwise, it may not find the key.
    file: ${HOME}/.github-agent-secrets/private-key.pem
```

While `/opt/github-agent-token` is mounted, `git` and `gh` use only this token, and `GIT_AUTH_TOKEN` is ignored. For a
host other than `github.com`, set the same `GH_HOST` in both containers.

# License

View license information for the software contained in this image.

As with all Docker images, these likely also contain other software which may be under other licenses (such as Bash, etc from the base distribution, along with any direct or indirect dependencies of the primary software being contained).

As for any pre-built image usage, it is the image user's responsibility to ensure that any use of this image complies with any relevant licenses for all software contained within.
