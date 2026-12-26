# emacs-dir [pid]: print the directory of what Emacs shows: the top of its project, else the
# file's own folder. With a pid, only of the Emacs that is that process. Exit 1 without an answer:
# no server, one too busy to answer at once, or a remote file.
want=${1:-}
lisp='(with-current-buffer (window-buffer (frame-selected-window))
  (let ((dir default-directory))
    (format "%d %s" (emacs-pid)
            (if (file-remote-p dir) ""
              (expand-file-name (or (locate-dominating-file dir ".git") dir))))))'

# -a false: an ALTERNATE_EDITOR in the environment must not start an editor when there is no server
out=$(timeout 0.3 neomacsclient -s neomacs -a false -e "$lisp" 2>/dev/null) || exit 1
out=${out#\"}
out=${out%\"}
dir=${out#* }
[ -z "$want" ] || [ "${out%% *}" = "$want" ] || exit 1
[ -n "$dir" ] && [ -d "$dir" ] || exit 1
printf '%s\n' "$dir"
