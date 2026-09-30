#!/usr/bin/env bash
#
# Puts the student's repository in the starting state of a section of the
# workshop, locally and on GitHub.
#
#   ./setup.sh <section>            e.g. ./setup.sh 02, run from inside your clone
#   ./setup.sh -d <repo> <section>  use the clone in <repo>
#   ./setup.sh -f <section>         do not ask for confirmation
#   ./setup.sh -t <dir>             write the files of the template repository in <dir>
#
# The whole content and history of the repository are replaced, then pushed
# to GitHub with --force, so that the students never have to force-push
# themselves. Running it again is also the way to get a clean state back.
#
# It is shipped as a plain script, so it must run on Linux and on macOS
# (bash 3.2, BSD tools): no GNU-only option such as sed -i.

set -euo pipefail

REPO=""
FORCE=0
TEMPLATE=""

usage() {
    echo "Usage: $0 [-f] [-d <repo>] <section>"
    echo "       $0 -t <dir>"
    echo "Sections with a starting state: 01 02 03 04 05"
    exit 1
}

die() {
    echo "$*" >&2
    exit 1
}

while getopts "fd:t:" opt; do
    case "$opt" in
        f) FORCE=1 ;;
        d) REPO="$OPTARG" ;;
        t) TEMPLATE="$OPTARG" ;;
        *) usage ;;
    esac
done
shift $((OPTIND - 1))
if [ -z "$TEMPLATE" ]; then
    [ $# -eq 1 ] || usage
    SECTION="$1"
fi

# ---------------------------------------------------------------------------
# Commits made by the script are signed by fictional teammates, with fixed
# dates, so that every student gets exactly the same history and hashes.
# ---------------------------------------------------------------------------

DAY=0

as() {
    # as <alice|bob> <message>: commit what is staged in the name of a teammate
    local name email
    case "$1" in
        alice) name="Alice Martin"; email="alice@example.com" ;;
        bob)   name="Bob Durand";   email="bob@example.com" ;;
    esac
    DAY=$((DAY + 1))
    local date
    date="2026-03-$(printf '%02d' "$DAY")T10:00:00+01:00"
    GIT_AUTHOR_NAME="$name" GIT_AUTHOR_EMAIL="$email" GIT_AUTHOR_DATE="$date" \
    GIT_COMMITTER_NAME="$name" GIT_COMMITTER_EMAIL="$email" GIT_COMMITTER_DATE="$date" \
        git -c commit.gpgsign=false -c core.hooksPath=/dev/null commit -q -m "$2"
}

merge_as() {
    # merge_as <alice|bob> <branch> [conflict resolution callback]
    local who="$1" branch="$2"
    if ! git -c core.hooksPath=/dev/null merge -q --no-ff --no-commit "$branch" >/dev/null 2>&1; then
        "$3"
        git add -A
    fi
    as "$who" "Merge branch '$branch'"
}

# ---------------------------------------------------------------------------
# Project files
# ---------------------------------------------------------------------------

write_makefile() {
    cat > Makefile <<'EOF'
NAME	=	reverse

SRC	=	src/main.c	\
		src/my_putstr.c	\
		src/my_strlen.c	\
		src/my_revstr.c

OBJ	=	$(SRC:.c=.o)

CFLAGS	=	-Wall -Wextra -I include

all:	$(NAME)

$(NAME):	$(OBJ)
	$(CC) -o $(NAME) $(OBJ)

clean:
	rm -f $(OBJ)

fclean:	clean
	rm -f $(NAME)

re:	fclean all

.PHONY:	all clean fclean re
EOF
}

write_readme() {
    cat > README.md <<'EOF'
# reverse

Prints the given text reversed.

## Build

```
make
```

## Usage

```
./reverse "Hello World"
```
EOF
}

# write_header [puterr]: with "puterr", also declares my_puterr
write_header() {
    local puterr=""
    [ "${1:-}" = puterr ] && puterr="void my_puterr(char const *str);
"
    mkdir -p include
    cat > include/my.h <<EOF
#ifndef MY_H_
    #define MY_H_

void my_putstr(char const *str);
${puterr}int my_strlen(char const *str);
char *my_revstr(char *str);

#endif /* MY_H_ */
EOF
}

write_putstr() {
    mkdir -p src
    cat > src/my_putstr.c <<'EOF'
#include <unistd.h>
#include "my.h"

void my_putstr(char const *str)
{
    write(1, str, my_strlen(str));
}
EOF
}

write_strlen() {
    mkdir -p src
    cat > src/my_strlen.c <<'EOF'
#include "my.h"

int my_strlen(char const *str)
{
    int len = 0;

    while (str[len] != '\0')
        len++;
    return len;
}
EOF
}

write_strlen_buggy() {
    cat > src/my_strlen.c <<'EOF'
#include "my.h"

int my_strlen(char const *str)
{
    int len = 0;

    while (str[len++] != '\0');
    return len;
}
EOF
}

write_revstr() {
    mkdir -p src
    cat > src/my_revstr.c <<'EOF'
#include "my.h"

char *my_revstr(char *str)
{
    int start = 0;
    int end = my_strlen(str) - 1;
    char tmp;

    while (start < end) {
        tmp = str[start];
        str[start] = str[end];
        str[end] = tmp;
        start++;
        end--;
    }
    return str;
}
EOF
}

# write_main [function used to print the usage] [usage message]
write_main() {
    local print="${1:-my_putstr}"
    local usage="${2:-Usage: ./reverse <text>\\n}"
    mkdir -p src
    cat > src/main.c <<EOF
#include "my.h"

int main(int ac, char **av)
{
    if (ac != 2) {
        $print("$usage");
        return 84;
    }
    my_putstr(my_revstr(av[1]));
    my_putstr("\\n");
    return 0;
}
EOF
}

write_puterr() {
    cat >> src/my_putstr.c <<'EOF'

void my_puterr(char const *str)
{
    write(2, str, my_strlen(str));
}
EOF
    write_header puterr
}

# The GitHub Actions workflow that checks a section, started by hand from the
# Actions tab. It downloads the check binary from the template repository, so
# that it works on every state, even those where check is not committed. The
# student's Epiwork pairing code comes from the CHECKER_KEY secret of the
# repository, so that check can print the flag of the section. In section 06,
# the partner who does not own the repository types their own code instead.
# Changing it changes the hashes of every commit created by this script.
write_workflow() {
    mkdir -p .github/workflows
    cat > .github/workflows/check.yml <<'EOF'
name: Check

run-name: Check section ${{ inputs.section }}

on:
  workflow_dispatch:
    inputs:
      section:
        description: Section to check
        required: true
        type: choice
        options: ["00", "01", "02", "03", "04", "05", "06"]
      pairing_code:
        description: Your pairing code, only if this is not your repository (section 06)
        required: false
        type: string

jobs:
  check:
    runs-on: ubuntu-24.04
    steps:
      - uses: actions/checkout@v5
        with:
          fetch-depth: 0

      - name: Download the checker
        run: |
          curl -fsSL -o "$RUNNER_TEMP/check" \
            https://github.com/Kernyx-Labs/Git-Workshop-Template/raw/main/check
          chmod +x "$RUNNER_TEMP/check"
          echo "CHECKER_STATE=$RUNNER_TEMP/checker" >> "$GITHUB_ENV"

      - name: Load the pairing code
        env:
          CHECKER_KEY: ${{ secrets.CHECKER_KEY }}
          PAIRING_CODE: ${{ inputs.pairing_code }}
        run: |
          if [ -n "$PAIRING_CODE" ]; then
            echo "::add-mask::$PAIRING_CODE"
            KEY="$PAIRING_CODE"
          else
            KEY="$CHECKER_KEY"
          fi
          if [ -z "$KEY" ]; then
            echo "::error::No pairing code. Copy the pairing code of your Epiwork workshop page into a secret named CHECKER_KEY: Settings > Secrets and variables > Actions > New repository secret."
            exit 1
          fi
          "$RUNNER_TEMP/check" --pair "$KEY" > /dev/null \
            || { echo "::error::This is not a valid pairing code: check the CHECKER_KEY secret, or the code you typed."; exit 1; }

      - name: Check section ${{ inputs.section }}
        env:
          SECTION: ${{ inputs.section }}
        run: |
          set -o pipefail
          "$RUNNER_TEMP/check" "$SECTION" | tee "$RUNNER_TEMP/result"

      - name: Summary
        if: always()
        run: |
          {
            echo '```'
            sed -e 's/\x1b\[[0-9;]*m//g' -e '/^::/d' "$RUNNER_TEMP/result" 2>/dev/null
            echo '```'
          } >> "$GITHUB_STEP_SUMMARY"
EOF
}

write_gitignore() {
    cat > .gitignore <<'EOF'
*.o
reverse
EOF
}

# ---------------------------------------------------------------------------
# States
# ---------------------------------------------------------------------------

state_01() {
    # The project as it is in the template repository, without any history.
    write_makefile
    write_readme
    write_header
    write_putstr
    write_strlen
    write_revstr
    write_main
    write_workflow
}

repo_01() {
    # The repository right after it was created from the template.
    git init -q -b main
    state_01
    git add -A && as alice "Initial commit"
}

state_02() {
    # A team history of a few commits, one of which silently broke the program,
    # plus some mess left in the working directory and the staging area.
    git init -q -b main

    write_makefile
    write_readme
    write_workflow
    git add -A && as alice "chore: initial commit with Makefile and README"

    write_header
    write_putstr
    write_strlen
    git add -A && as bob "feat: add my_putstr and my_strlen"

    write_revstr
    git add -A && as alice "feat: add my_revstr"

    write_main
    git add -A && as bob "feat: add the main program"

    cat >> README.md <<'EOF'

Example: `./reverse hello` prints `olleh`.
EOF
    git add -A && as alice "docs: add an example to the README"

    write_strlen_buggy
    git add -A && as bob "refactor: simplify my_strlen"

    write_gitignore
    git add -A && as alice "chore: add a .gitignore"

    cat >> README.md <<'EOF'

## Exit status

`reverse` returns 0 on success and 84 when it is called with a wrong
number of arguments.
EOF
    git add -A && as bob "docs: document the exit status"

    # The mess: an unwanted edit, and a personal file staged by mistake.
    cat >> README.md <<'EOF'

TEST TEST asdfghjkl
EOF
    cat > notes.txt <<'EOF'
my personal notes, do NOT commit this
- ask Bob why the program prints nothing
EOF
    git add notes.txt
}

state_03() {
    state_02
    git restore --staged notes.txt
    rm notes.txt
    git restore README.md
    git -c core.hooksPath=/dev/null revert --no-commit \
        "$(git log --format=%H -n1 --grep='^refactor: simplify my_strlen$')"
    as alice "Revert \"refactor: simplify my_strlen\""
}

state_04() {
    # Two branches that edit the same line of main.c in different ways.
    state_03

    git switch -q -c feature/french-usage
    write_main my_putstr 'Utilisation : ./reverse <texte>\n'
    git add -A && as bob "feat: translate the usage message to French"

    git switch -q main
    git switch -q -c feature/usage-on-stderr
    write_puterr
    write_main my_puterr
    git add -A && as alice "feat: print the usage message on the error output"

    git switch -q main
    local makefile
    makefile="$(cat Makefile)"
    printf '%s\n' "${makefile/-Wall -Wextra -I include/-Wall -Wextra -Werror -I include}" > Makefile
    git add -A && as alice "build: turn warnings into errors"
}

resolve_04() {
    write_main my_puterr 'Utilisation : ./reverse <texte>\n'
}

state_05() {
    state_04
    merge_as alice feature/french-usage
    merge_as alice feature/usage-on-stderr resolve_04
    git branch -q -D feature/french-usage feature/usage-on-stderr
}

# ---------------------------------------------------------------------------
# Main. Everything is in a function so that bash has read the whole script
# before it deletes the old content of the repository, this script included.
# ---------------------------------------------------------------------------

main() {
    if [ -n "$TEMPLATE" ]; then
        mkdir -p "$TEMPLATE"
        cd "$TEMPLATE"
        state_01
        echo "Template files written in $TEMPLATE (add this script and the check binary next to them)"
        exit 0
    fi

    case "$SECTION" in
        01|02|03|04|05) ;;
        *) usage ;;
    esac

    if [ -z "$REPO" ]; then
        REPO="$(git rev-parse --show-toplevel 2>/dev/null)" \
            || die "Run this command from inside the repository you cloned in section 00, or give its path with -d."
    fi
    cd "$REPO" 2>/dev/null || die "$REPO does not exist."
    REPO="$(pwd)"

    case "$REPO" in
        /|"$HOME") die "Refusing to replace '$REPO'." ;;
    esac
    [ -d .git ] || die "$REPO is not the root of a git repository."
    [ -f setup.sh ] || [ -f check ] || [ -f src/main.c ] \
        || die "$REPO does not look like the workshop repository."
    URL="$(git remote get-url origin 2>/dev/null)" \
        || die "This repository has no 'origin' remote: clone your repository from GitHub (section 00)."

    if [ "$FORCE" -eq 0 ]; then
        echo "This replaces the content and the whole history of:"
        echo "  - your local repository  $REPO"
        echo "  - its copy on GitHub     $URL"
        echo "with the starting state of section $SECTION. Your uncommitted changes will be lost."
        printf "Continue? [y/N] "
        read -r answer
        case "$answer" in
            y|Y|yes) ;;
            *) die "Aborted." ;;
        esac
    fi

    # Build the new state aside, keeping the workshop tools.
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    mkdir "$TMP/repo" "$TMP/tools"
    for tool in setup.sh check; do
        [ -f "$tool" ] && cp -p "$tool" "$TMP/tools/"
    done
    if [ "$SECTION" = 01 ]; then
        (cd "$TMP/repo" && repo_01)
    else
        (cd "$TMP/repo" && "state_$SECTION")
    fi

    # Swap the old repository for the new one.
    find "$REPO" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    cp -a "$TMP/repo/." "$REPO/"
    cp -p "$TMP"/tools/* "$REPO/" 2>/dev/null || true
    printf '/setup.sh\n/check\n' >> .git/info/exclude
    git remote add origin "$URL"

    echo "Pushing the new state to GitHub..."
    if ! git push -q --force --prune origin 'refs/heads/*:refs/heads/*'; then
        die "The push to $URL failed. Check your connection and your SSH key (ssh -T git@github.com), then run this command again."
    fi
    git branch -q --set-upstream-to=origin/main main

    echo "Section $SECTION ready in $REPO, and on GitHub."
}

main
