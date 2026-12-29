"""PreToolUse guard for this project.

Denies tool calls that would touch live systems or pinned files:
- herdr commands other than read-only inspection (no attach, start, send,
  focus, create, stop, update); tests use fake Herdr sockets instead.
- gh release commands that publish or change a release.
- edits to Package.resolved, and `swift package update`, which rewrites it.

Runs with the system Python, reads the hook JSON from standard input, and
prints a deny decision as JSON. Anything it does not recognise is allowed.
"""
import json
import os
import shlex
import sys

OPERATORS = {";", "&&", "||", "|", "&", "(", ")", "|&"}
HERDR_GLOBAL_OPTIONS = {"--session", "--machine", "--remote"}
HERDR_READ_ONLY_COMMANDS = {"status", "api", "completion", "help", "--help", "-h", "--version", "-V"}
HERDR_READ_ONLY_ACTIONS = {"list", "get", "status", "show", "--help", "-h", "help"}
GH_RELEASE_WRITES = {"create", "upload", "edit", "delete", "delete-asset"}
FILE_WRITERS = {"rm", "mv", "cp", "tee", "truncate", "ln"}


def deny(reason):
    json.dump({"hookSpecificOutput": {
        "hookEventName": "PreToolUse",
        "permissionDecision": "deny",
        "permissionDecisionReason": reason,
    }}, sys.stdout)
    sys.exit(0)


def commands(text):
    """Split a shell command line into simple commands (lists of words)."""
    lexer = shlex.shlex(text, posix=True, punctuation_chars=";&|()")
    lexer.whitespace_split = True
    current = []
    for token in lexer:
        if token in OPERATORS:
            if current:
                yield current
            current = []
        else:
            current.append(token)
    if current:
        yield current


def strip_prefix(words):
    """Drop env assignments and wrappers so the program name comes first."""
    while words and ("=" in words[0] and not words[0].startswith("-")
                     or words[0] in {"env", "command", "exec", "nohup", "time", "sudo"}):
        words = words[1:]
    return words


def check_herdr(args):
    i = 0
    while i < len(args) and args[i] in HERDR_GLOBAL_OPTIONS:
        i += 2
    args = args[i:]
    if not args:
        deny("herdr with no command launches or attaches to a live session. "
             "Use fake Herdr sockets for tests (see AGENTS.md).")
    if args[0] in HERDR_READ_ONLY_COMMANDS:
        return
    if len(args) >= 2 and args[1] in HERDR_READ_ONLY_ACTIONS:
        return
    deny(f"`herdr {' '.join(args[:2])}` can change a live Herdr session. "
         "Only read-only herdr commands (list, get, status) are allowed; "
         "use fake Herdr sockets for tests.")


def check_gh(args):
    if len(args) >= 2 and args[0] == "release" and args[1] in GH_RELEASE_WRITES:
        deny(f"`gh release {args[1]}` changes a published release. "
             "Releases go through CI; keep them separate from local verification.")


def check_bash(text):
    try:
        parsed = list(commands(text))
    except ValueError:
        # Unbalanced quotes: fall back to a plain text check.
        if "herdr" in text or "gh release" in text:
            deny("Could not parse a command that mentions herdr or gh release.")
        parsed = []
    for words in parsed:
        words = strip_prefix(words)
        if not words:
            continue
        program = os.path.basename(words[0])
        if program == "herdr":
            check_herdr(words[1:])
        elif program == "gh":
            check_gh(words[1:])
        elif program == "swift" and words[1:3] == ["package", "update"]:
            deny("`swift package update` rewrites the pinned Package.resolved.")
        if any("Package.resolved" in w for w in words) and (
                program in FILE_WRITERS
                or program in {"sed", "perl"} and any(w.startswith("-i") or w == "-pi" for w in words)):
            deny("Package.resolved pins dependencies; do not edit it.")
    if "Package.resolved" in text and ">" in text.split("Package.resolved")[0][-4:]:
        deny("Package.resolved pins dependencies; do not write to it.")


def main():
    try:
        event = json.load(sys.stdin)
    except ValueError:
        return
    tool = event.get("tool_name", "")
    tool_input = event.get("tool_input") or {}
    if tool == "Bash":
        check_bash(tool_input.get("command", ""))
    elif tool in {"Edit", "Write", "MultiEdit", "NotebookEdit"}:
        path = tool_input.get("file_path") or tool_input.get("notebook_path") or ""
        if os.path.basename(path) == "Package.resolved":
            deny("Package.resolved pins dependencies; do not edit it.")


main()
