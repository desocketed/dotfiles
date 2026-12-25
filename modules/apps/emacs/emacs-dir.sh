# emacs-dir [pid]: print the directory of what Emacs shows: the top of its project, else the
# file's own folder. With a pid, only of the Emacs that is that process. Exit 1 without an answer:
# no server, one too busy to answer at once, or a remote file.
want=${1:-}
lisp='(with-current-buffer (window-buffer (frame-selected-window))
  (let ((dir default-directory))
    (format "%d %s" (emacs-pid)
            (if (file-remote-p dir) ""
              (expand-file-name (or (locate-dominating-file dir ".git") dir))))))'

# ask <client> [args]: the answer of one server, a quoted Lisp string
ask() {
	command -v "$1" >/dev/null || return 1
	out=$(timeout 0.3 "$@" -e "$lisp" 2>/dev/null) || return 1
	out=${out#\"}
	out=${out%\"}
	dir=${out#* }
	[ -z "$want" ] || [ "${out%% *}" = "$want" ] || return 1
	[ -n "$dir" ] && [ -d "$dir" ] || return 1
	printf '%s\n' "$dir"
}

ask emacsclient || ask neomacsclient -s neomacs
