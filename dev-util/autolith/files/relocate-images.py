#!/usr/bin/env python3
"""Patch Autolith image builders in the unpacked source root. Never read-eval Lisp."""
import argparse
from pathlib import Path
import re


class Form(list):
    """A list with source offsets. Reader-prefixed data is opaque to searches."""


def require(ok, expected):
    if not ok:
        raise ValueError(expected)


def tokens(source):
    pattern = re.compile(
        r'''\s+|;[^\n]*|#\||"(?:\\.|[^"\\])*"|#\\(?:\w+|.)|'''
        r'''#'|#[+-]|#[pP](?=")|[()'`]|,@?|(?:#[:oO])?(?:\\.|\|(?:\\.|[^|\\])*\||[^\s()'";`,#|\\])+''',
        re.S)
    pos = 0
    while pos < len(source):
        match = pattern.match(source, pos)
        require(match, f"malformed or unsupported reader syntax at offset {pos}")
        word = match[0]
        pos = match.end()
        if word == "#|":
            depth = 1
            for mark in re.finditer(r"#\||\|#", source[pos:]):
                depth += 1 if mark[0] == "#|" else -1
                if not depth:
                    pos += mark.end()
                    break
            require(not depth, "unterminated block comment")
        elif not word.isspace() and not word.startswith(";"):
            yield word, match.start(), pos


def parse(source):
    stream = iter(tokens(source))

    def read(token):
        require(token, "missing form after reader prefix")
        word, start, end = token
        if word == "(":
            form = Form()
            form.start = start
            for child in stream:
                if child[0] == ")":
                    form.end = child[2]
                    return form
                form.append(read(child))
            raise ValueError(f"unclosed list at offset {start}")
        require(word != ")", f"unexpected ')' at offset {start}")
        if word in ("#+", "#-"):
            return (word, read(next(stream, None)), read(next(stream, None)))
        if word in ("'", "#'", "`", "#p", "#P"):
            return (word, read(next(stream, None)))
        require(word not in (",", ",@"), "unsupported unquote")
        return word if word.startswith('"') or "|" in word or "\\" in word else word.lower()

    return [read(t) for t in stream]


def lists(forms):
    for form in forms:
        if isinstance(form, Form) and form[:1] != ["quote"]:
            yield form
            yield from lists(form)


def one(forms, *prefix):
    found = [f for f in forms if isinstance(f, Form) and f[:len(prefix)] == list(prefix)]
    require(len(found) == 1, f"expected one {' '.join(map(str, prefix))} form, found {len(found)}")
    return found[0]


def direct(parent, *prefix):
    form = one(lists(parent), *prefix)
    require(any(f is form for f in parent), f"expected direct {' '.join(map(str, prefix))} form in {parent[0]}")
    return form


def callback(form, key):
    value = form[form.index(key)+1] if form.count(key) == 1 else None
    require(isinstance(value, tuple) and value[0] == "#'" and isinstance(value[1], str),
            f"expected one {key} #'function in {form[0]}")
    return value[1]


def option(form, key, name):
    found = callback(form, key)
    require(found == name, f"expected {key} #'{name} in {form[0]}, found #'{found}")


def hook(name, args=""):
    return f"(uiop:symbol-call '#:autolith-gentoo-fhs '#:{name}{args})"


RELOCATE = hook("relocate-to-live-source-root", " source-root")
STASH = hook("stash-dump-source-root")
SETUP = ['(load (merge-pathnames "script/gentoo-fhs.lisp" source-root))',
         hook("install-compile-namestring-hook")]


class Patch:
    def __init__(self, text):
        self.text = text
        self.forms = parse(text)
        self.edits = []
        for f in lists(self.forms):
            require(("'", "#:autolith-gentoo-fhs") not in f and '"script/gentoo-fhs.lisp"' not in f,
                    "Gentoo relocation hook already present")

    def insert(self, parent, anchor, *values, after=False, replace=False):
        # Apply to an independent representation too, to check the rendered spans.
        offset = parent.index(anchor) + int(after)
        parent[offset:offset + int(replace)] = parse(" ".join(values))
        indent = " " * (anchor.start - self.text.rfind("\n", 0, anchor.start) - 1)
        sep = "\n" + indent
        start = anchor.end if after else anchor.start
        value = sep.join(values)
        if not replace:
            value = sep + value if after else value + sep
        self.edits.append((start, anchor.end if replace else start, value))

    def render(self):
        text = self.text
        for start, end, value in sorted(self.edits, reverse=True):
            text = text[:start] + value + text[end:]
        require(parse(text) == self.forms, "patched forms differ from plan")
        return text

    def builder(self):
        # Some scripts also have a separate registry setup let*.
        return one((f for f in self.forms if isinstance(f, Form) and f[:1] == ["let*"]
                    and any(isinstance(b, Form) and b[:1] == ["source-root"] for b in f[1])),
                   "let*")

    def function(self, name):
        return one(self.forms, "defun", name)


def active(p, clients):
    # Both savers name the functions to patch, so upstream can rename them.
    save = direct(p.function("active-image-save"), "image-save")
    install = one(lists(p.function("active-image-install")), "image-install")
    for key in (":toplevel", ":prepare"):
        option(install, key, callback(save, key))

    entry = p.function(callback(save, ":toplevel"))
    handler = direct(entry, "handler-case")
    body = handler[1]
    require(body[:1] == ["let"] and len(one(body[1], "source-root")) == 2,
            "expected source-root binding in handler-case")
    env = direct(body, "platform-setenv", '"AUTOLITH_SOURCE_ROOT"')
    dispatch = direct(body, "restart-case")
    require(env[2:] == [["namestring", "source-root"]] and env.start < dispatch.start,
            "expected source-root assignment before restart-case")
    for name in (["main", "daemon-main"] if clients else ["main"]):
        require(one(lists(entry), name) in lists(dispatch[1:2]), f"expected {name} in dispatch")
    p.insert(body, env, RELOCATE, after=True)

    saver = p.function(callback(save, ":prepare"))
    require(saver[2] == [], "expected zero-argument saver")
    require(any(f[:1] == ["setf"] and "*active-application*" in f for f in lists(saver)),
            "expected active application cleanup in saver")
    for f in saver[3:]:
        if isinstance(f, str) and f.startswith('"') or isinstance(f, Form) and f[:1] == ["declare"]:
            continue
        require(isinstance(f, Form), "expected saver cleanup after declarations")
        p.insert(saver, f, STASH)
        break
    else:
        raise ValueError("missing saver cleanup")


def recovery(p):
    run = p.function("recovery-run")
    body = one(run, "let")
    root = one(body[1], "source-root")
    require(root[1][:1] == ["uiop:ensure-directory-pathname"], "expected recovery root resolution")
    branch = one(body, "if")
    require(len(body) == 3, "expected probe decision immediately after source-root binding")
    require(branch[1] == ["equal", ["rest", "arguments"], ("'", ['"--probe"'])] and
            len(branch) == 4 and branch[3][0] == "let" and
            one(branch[3][1], "context")[1] == one(lists(run), "recovery-context-create") == ["recovery-context-create", "source-root"],
            "expected recovery context only in non-probe branch")
    p.insert(body, branch, f"""(unless (equal (rest arguments) '("--probe")) {RELOCATE})""")
    save = p.function("recovery-image-save")
    call = direct(save, "sb-ext:save-lisp-and-die")
    option(call, ":toplevel", "recovery-main")
    require(call[1] == ["namestring", "pathname"] and
            direct(save, "ensure-directories-exist", "pathname").start < call.start,
            "expected save after creating recovery directory")
    p.insert(save, call, STASH)


def load_path(path):
    return ["load", ["merge-pathnames", f'"{path}"', "source-root"]]


def setup(body, variable):
    found = [f for f in lists(body) if f == ["load", variable] or
             f[:2] == ["unless", ["autolith-script-load-dependencies", "project-setup"]]]
    require(len(found) == 1 and found[0] in body,
            f"expected one direct dependency setup, found {len(found)}")
    return found[0]


def autolith_call(forms, name):
    return one(forms, "uiop:symbol-call", ("'", "#:autolith"), ("'", "#:" + name))


def build_active(p):
    body = p.builder()
    deps = setup(body, "project-setup")
    sandbox = one([f for f in lists(body) if f == load_path("script/build-sandbox.lisp")], "load")
    system = direct(body, "asdf:load-system")
    require(one(lists(p.forms), "asdf:load-system") is system and system[1:] in ([":autolith"], [":autolith/clients"]), "unexpected runtime system")
    dispatch = one(body, "cond")
    require(sandbox in body and deps.start < sandbox.start < system.start < dispatch.start,
            "expected dependency setup, sandbox, system load, then saver dispatch")
    require(len(dispatch) == 3 and dispatch[1][0] in ("child-core", "child-p") and dispatch[2][0] == "t",
            "expected child and parent saver branches")
    for branch, name in zip(dispatch[1:], ("active-image-save", "active-image-install")):
        require(autolith_call(lists(body), name) in branch, f"misplaced {name}")
    p.insert(body, deps, *SETUP, after=True)
    p.insert(body, system, hook("install-live-source-root-record"), after=True)
    return system[1] == ":autolith/clients"


def build_recovery(p):
    body = p.builder()
    labels = one(body, "labels")
    require(setup(body, "quicklisp-setup").start < labels.start, "expected parent setup before labels")
    child = one(labels[1], "load-recovery-source")
    branch = one(labels, "if", "child-p")
    require(len(branch) == 4 and branch[2][0] == "progn"
            and one(lists(labels[2:]), "load-recovery-source") == ["load-recovery-source"]
            and one(branch[2], "load-recovery-source").start <
            autolith_call(branch[2], "recovery-image-save").start, "expected recovery child load before save")
    loads = [f for f in lists(body) if f == ["autolith-script-load-system", ":serapeum"] or
             f == ["uiop:symbol-call", ("'", "#:ql"), ("'", "#:quickload"), ":serapeum", ":silent", "t"]]
    require(len(loads) == 1 and loads[0] in child, f"expected one child Serapeum load, found {len(loads)}")
    runtime = one([f for f in lists(p.forms) if f == load_path("recovery/runtime.lisp")], "load")
    require(runtime in child and loads[0].start < runtime.start, "expected child runtime load after Serapeum")
    p.insert(child, loads[0], *SETUP)
    wrapper = hook("call-with-translated-source-namestring", " runtime (lambda () (load runtime))")
    p.insert(child, runtime, f'(let ((runtime (merge-pathnames "recovery/runtime.lisp" source-root))) {wrapper})',
             replace=True)


def plan(path, operation, *args):
    try:
        patch = Patch(Path(path).read_bytes().decode())
        result = operation(patch, *args)
        return patch.render().encode(), result
    except (OSError, ValueError, IndexError, TypeError, RecursionError) as exc:
        raise SystemExit(f"{path}: {operation.__name__}: expected compatible Lisp forms: {exc}") from None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="verify all edits without writing")
    args = parser.parse_args()
    changes = {}

    def prepare(name, operation, *args):
        path = Path(name)
        changes[path], result = plan(path, operation, *args)
        return result

    clients = prepare("script/build-active.lisp", build_active)
    prepare("src/startup/active-image.lisp", active, clients)
    prepare("recovery/runtime.lisp", recovery)
    prepare("script/build-recovery.lisp", build_recovery)
    if not args.check:
        for path, content in changes.items():
            path.write_bytes(content)


if __name__ == "__main__":
    main()
