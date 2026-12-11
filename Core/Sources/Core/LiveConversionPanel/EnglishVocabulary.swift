import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// 開発の場面でよく打つのに、一般の英単語の語彙には入っていない言葉と製品名（小文字）
///
/// 一般の英単語の語彙（`CommonEnglishWordChecker`）は、よく使われる語だけを含むので、`config`・`rebase` のような
/// 開発の言葉や `GitHub`・`Dependabot` のような製品名が抜ける。それを補う。
/// ローマ字としても読める語（`jira`＝じら、`api`＝あぴ、`ui`＝うい、`ide`＝いで、`uri`＝うり、`sudo`＝すど）は、日本語の文の一部を
/// 英語と誤る（「閉じられた」の jira）ので入れない。大文字で打てば大文字で始まる語の規則で英語になる
public enum DeveloperVocabulary {
    public static let words: Set<String> = [
        // 開発の言葉
        "app", "apps", "async", "auth", "backend", "bool", "boolean", "bugfix", "changelog", "chmod", "ci", "cli",
        "codebase", "schema", "schemas", "config", "configs", "cron", "css", "csv", "dataset", "debug", "debugger", "dev", "devops", "diff", "dns",
        "dockerfile", "dotfiles", "endpoint", "enum", "env", "frontend", "func", "gist", "grep", "gui", "hotfix", "html", "http",
        "https", "init", "json", "jwt", "lint", "linter", "localhost", "makefile", "markdown", "merge", "middleware",
        "monorepo", "namespace", "npm", "oauth", "os", "param", "params", "pdf", "ping", "pnpm", "readme", "rebase", "refactor",
        "regex", "repo", "repos", "rollback", "runtime", "sdk", "sql", "ssh", "ssd", "stderr", "stdin", "stdout", "struct",
        "submodule", "svg", "toml", "tsx", "url", "urls", "usb", "utf", "uuid", "vpn", "webhook", "wifi",
        "xml", "yaml", "yml",
        // Linux のコマンド（一般の英単語の語彙にないもの）。ローマ字としても読める名前（sudo・su・du・nano・vi・node・deno・man・tee）と、
        // 日本語を打つ途中の綴りと重なりやすい 2 文字の名前（ip・ss・dd・od・nl・tr・sh）は入れない
        "awk", "bzip", "cd", "chattr", "chgrp", "chown", "chroot", "chsh", "cmake", "cp", "crontab", "df", "dirname", "dmesg", "dnf",
        "dpkg", "egrep", "emacs", "eval", "exec", "fd", "fdisk", "fgrep", "fsck", "ftp", "fzf", "gcc", "gdb", "gpg", "groupadd",
        "gunzip", "hexdump", "hostname", "htop", "ifconfig", "ifdown", "ifup", "iostat", "iotop", "iptables", "journalctl", "jq",
        "kill", "killall", "kubectl", "ldconfig", "ldd", "ln", "ls", "lsattr", "lsblk", "lscpu", "lsmod", "lsof", "lspci", "lsusb",
        "mkdir", "mkfs", "mktemp", "modprobe", "mtr", "mv", "nc", "ncdu", "netcat", "netstat", "nmcli", "nohup", "nproc", "npx",
        "nslookup", "nvm", "openssl", "passwd", "pgrep", "pip", "pipx", "pkill", "podman", "poweroff", "printf", "ps", "pwd",
        "readlink", "realpath", "rev", "rg", "ripgrep", "rm", "rmdir", "rpm", "rsync", "scp", "sed", "seq", "sftp", "socat",
        "sshd", "sshfs", "strace", "sysctl", "systemctl", "tcpdump", "telnet", "tmux", "traceroute", "ufw", "ulimit", "umount",
        "uniq", "updatedb", "useradd", "userdel", "usermod", "vmstat", "wc", "wget", "whereis", "whois", "xargs", "xxd", "xz",
        "zgrep",
        // 製品名・サービス名・言語
        "android", "ansible", "aws", "azure", "bitbucket", "chatgpt", "chrome", "chromium", "claude", "cloudflare", "codex",
        "confluence", "copilot", "cursor", "datadog", "dependabot", "discord", "django", "docker", "dropbox", "eslint", "figma",
        "firebase", "firefox", "flutter", "gcp", "gemini", "git", "github", "gitlab", "golang", "gradle", "graphql", "grafana",
        "heroku", "homebrew", "ios", "ipad", "ipados", "iphone", "java", "javascript", "jenkins", "jupyter", "kafka",
        "kotlin", "kubernetes", "laravel", "linux", "mac", "macbook", "macos", "mongodb", "mysql", "netlify", "nextjs", "nginx", "nodejs",
        "notion", "npm", "openai", "postgres", "postgresql", "prettier", "prometheus", "python", "pytorch", "rails", "react",
        "redis", "redux", "renovate", "rust", "safari", "sentry", "slack", "spotify", "sqlite", "svelte", "swift", "swiftui",
        "tailwind", "terraform", "trello", "typescript", "ubuntu", "unity", "vercel", "vim", "vite", "vscode", "vue", "webpack",
        "windows", "xcode", "youtube", "zoom", "zsh"
    ]

    public static func contains(_ word: String) -> Bool {
        let word = word.lowercased()
        if Self.words.contains(word) {
            return true
        }
        // 複数形（「configs」「repos」）
        return word.count > 3 && word.hasSuffix("s") && Self.words.contains(String(word.dropLast()))
    }
}

/// 一般の英単語の辞書引きに、開発の言葉と製品名（`DeveloperVocabulary`）を足したもの
public struct LayeredEnglishWordChecker<Common: EnglishWordChecker>: EnglishWordChecker {
    let common: Common

    public init(common: Common) {
        self.common = common
    }

    public func isEnglishWord(_ word: String) -> Bool {
        DeveloperVocabulary.contains(word) || self.common.isEnglishWord(word)
    }
}

#if canImport(NaturalLanguage)
/// よく使われる英単語かを、NaturalLanguage の英単語の語彙（約 5.7 万語）で判定する
///
/// スペルチェッカーは `noli`・`kins`・`cig`・`gato` のような、まず打たない語まで英単語と認めるため、日本語のローマ字の
/// 一部を英単語と誤る原因になっていた。語彙はよく使われる語に限られるので、こうした語を弾ける
public struct CommonEnglishWordChecker: EnglishWordChecker, @unchecked Sendable {
    private let embedding: NLEmbedding

    /// 語彙を読めないとき（語彙のデータがない環境）は `nil`
    public init?() {
        guard let embedding = NLEmbedding.wordEmbedding(for: .english) else {
            return nil
        }
        self.embedding = embedding
    }

    public func isEnglishWord(_ word: String) -> Bool {
        self.embedding.contains(word.lowercased())
    }
}
#endif
