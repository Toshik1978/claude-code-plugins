# GitHub issues

This superpowers is a fork maintained in `Toshik1978/claude-code-plugins`;
its issues are triaged there first, and the maintainer forwards anything
upstream-caused to the upstream project. Search and file against the fork.

Use `gh` when it is installed and authenticated; it handles auth, rate
limits, and JSON. Fall back to the public API with curl, then to a URL
your partner opens.

## Search

```bash
gh search issues --repo Toshik1978/claude-code-plugins --limit 10 "<terms>" \
  --json number,state,title --jq '.[] | "\(.number)\t\(.state)\t\(.title)"'
```

Without `gh` (unauthenticated, 10 requests a minute):

```bash
curl -s -H "Accept: application/vnd.github+json" \
  "https://api.github.com/search/issues?q=repo:Toshik1978/claude-code-plugins+is:issue+<url-encoded terms>&per_page=10" \
  | jq -r '.items[] | "\(.number)\t\(.state)\t\(.title)"'
```

Without curl, hand over `https://github.com/Toshik1978/claude-code-plugins/issues?q=<terms>`.

## File

Write the filled `templates/issue.md` to the workspace and show the exact
text. After approval:

```bash
gh issue create --repo Toshik1978/claude-code-plugins --title "<title>" --body-file <path>
```

The template footer marks the issue as filed with this skill. `gh` cannot
attach files: give your partner the bundle path to attach through the
browser after the issue exists.

Without `gh`, hand over a prefilled link:

```
https://github.com/Toshik1978/claude-code-plugins/issues/new?title=<url-encoded title>&body=<url-encoded body>
```

GitHub rejects URLs over about 8,000 characters; past that, send the link
with the title only and tell your partner to paste the body from the file.
