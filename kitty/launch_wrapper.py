# Loaded by kitty (0.51.1 does, versions too old for it ignore it; see "launch
# wrapper" in its docs): what this returns is put in front of the command of
# every window, tab and split the user opens, whether by a key, a session file
# or `kitty <command>`.
#
# Here: programs start with the .envrc of their directory (bin/with-direnv).

from pathlib import Path

# Found from the repo, as the config directory is a link into it
WITH_DIRENV = Path(__file__).resolve().parent.parent / "bin" / "with-direnv"


def prefix_for_launch(ctx):
    # The direnv hook of ~/.zshrc does it for shells
    if ctx.is_default_shell or not WITH_DIRENV.exists():
        return None
    cwd = Path(ctx.cwd)
    if any((d / ".envrc").is_file() for d in (cwd, *cwd.parents)):
        return [str(WITH_DIRENV)]
    return None
