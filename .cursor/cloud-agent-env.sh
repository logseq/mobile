# Shared PATH / toolchain env for Cloud Agent scripts and login shells.
# Safe to source from bash 3.2 and zsh. Does not start servers.

# Homebrew and common tools. Agent scripts run in bash and do not read ~/.zshrc.
if [ -d /opt/homebrew/bin ]; then
  case ":$PATH:" in
    *:/opt/homebrew/bin:*) ;;
    *) PATH="/opt/homebrew/bin:/opt/homebrew/sbin${PATH:+:$PATH}" ;;
  esac
fi

export HOMEBREW_NO_AUTO_UPDATE="${HOMEBREW_NO_AUTO_UPDATE:-1}"
# Host OCaml on macOS 26 + Xcode 27 must not detect pipe2/dup3 (see base-install-macos.sh).
export ac_cv_func_pipe2="${ac_cv_func_pipe2:-no}"
export ac_cv_func_dup3="${ac_cv_func_dup3:-no}"
export GIT_TERMINAL_PROMPT="${GIT_TERMINAL_PROMPT:-0}"
export OPAMYES="${OPAMYES:-1}"

if [ -z "${ANDROID_HOME:-}" ]; then
  if [ -d "$HOME/android-sdk" ]; then
    ANDROID_HOME="$HOME/android-sdk"
  elif [ -d /opt/homebrew/share/android-commandlinetools ]; then
    ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
  fi
fi
if [ -n "${ANDROID_HOME:-}" ]; then
  export ANDROID_HOME
  export ANDROID_SDK_ROOT="$ANDROID_HOME"
  case ":$PATH:" in
    *:"$ANDROID_HOME/platform-tools":*) ;;
    *) PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator${PATH:+:$PATH}" ;;
  esac
fi

if [ -z "${JAVA_HOME:-}" ]; then
  if [ -x /usr/libexec/java_home ]; then
    JAVA_HOME=$(/usr/libexec/java_home -v 21 2>/dev/null || /usr/libexec/java_home 2>/dev/null || true)
  elif [ -d /usr/lib/jvm/java-21-openjdk-amd64 ]; then
    JAVA_HOME=/usr/lib/jvm/java-21-openjdk-amd64
  fi
fi
if [ -n "${JAVA_HOME:-}" ]; then
  export JAVA_HOME
fi

export PATH

if command -v opam >/dev/null 2>&1; then
  eval "$(opam env --switch=5.5.0 --set-switch 2>/dev/null)" || true
fi
