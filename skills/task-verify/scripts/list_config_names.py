#!/usr/bin/env python3
"""設定ファイルのキー名・定数名・ホスト名だけを表示する。

値や元の行は表示しない。許可した形に一致した部分だけを出力するため、
解釈できない行があっても値は漏れず、「解釈できない行」の件数に数えられる。
URL やホストを示す語を含む解釈できない行は、行番号も表示する。

使い方: python3 list_config_names.py <ファイル> [...]
"""
import re
import sys

NAME = r"[A-Za-z_][A-Za-z0-9_.-]{0,79}"
ASSIGNMENTS = (
    re.compile(r"""\bdefine\s*\(\s*(['"])(?P<name>%s)\1\s*,(?P<value>.*)""" % NAME, re.I),
    re.compile(r"""^(?:-\s*)?(?:export\s+)?\$?(?P<quote>['"]?)(?P<name>%s)(?P=quote)\s*(?:=>|=|:(?=\s|$))(?P<value>.*)""" % NAME),
    re.compile(r"""^-\s*(['"])(?P<name>%s)=(?P<value>.*)\1\s*$""" % NAME),
)
# 複数行の値の途中（base64 の末尾など）を、値が空のキーと取り違えないための条件
PLAIN_NAME = re.compile(r"[A-Z][A-Z0-9_]*|[a-z][a-z0-9_-]*")
INCLUDE = re.compile(r"""\b(?:require|include)(?:_once)?\b.*?['"]/?([\w./-]+\.php)['"]""")
URL = re.compile(r"""[a-z][a-z0-9+.-]*://([^/\s'"?#]*)""", re.I)
HOST = re.compile(r"(?=.*[A-Za-z])[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+|localhost|\d{1,3}(?:\.\d{1,3}){3}")
HOST_KEY = re.compile(r"HOST|SERVER|DOMAIN|ENDPOINT|RELAY", re.I)
SECRET_KEY = re.compile(r"KEY|SALT|PASS|PWD|SECRET|TOKEN|CREDENTIAL|AUTH|NONCE", re.I)
SAFE = re.compile(
    r"true|false|null|on|off|yes|no|smtp|sendmail|mail|log|array|mailgun|ses|postmark|sendgrid|"
    r"sync|database|redis|sqs|local|development|staging|production|testing",
    re.I,
)


def bare(value):
    value = value.strip().rstrip(",;").strip()
    if value.endswith(")"):
        value = value[:-1].strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
        value = value[1:-1]
    return value.strip()


def host_of(authority):
    if "@" not in authority and re.search(r":(?!\d*$)", authority):
        return None
    host = re.sub(r":\d*$", "", authority.rpartition("@")[2])
    return host if HOST.fullmatch(host) else None


def describe(name, value):
    text = bare(value)
    if text == "":
        return "空"
    found = [host_of(a) or "判別できない" for a in URL.findall(value)]
    if not SECRET_KEY.search(name):
        if SAFE.fullmatch(text):
            return "値: " + text.lower()
        if HOST_KEY.search(name) and not found:
            expression = re.search(r"[.$(]", text)
            found = [host_of(text) or ("判別できない" if expression else "ドメイン名ではない")]
    return "ホスト: " + ", ".join(dict.fromkeys(found)) if found else "値あり"


def is_key(match):
    return bool(match["value"].strip(" ='\"")) or bool(PLAIN_NAME.fullmatch(match["name"]))


def open_quote(value):
    """値の引用符がその行で閉じていなければ、その引用符を返す。"""
    value = value.strip()
    if value[:1] in ("'", '"') and value[0] not in re.sub(r"\\.", "", value[1:]):
        return value[0]
    return None


def report_unknown(path, number, line):
    if "://" in line or HOST_KEY.search(line):
        print(f"{path}:{number}: 解釈できない行（通信先を含みうる）")
    return 1


def scan(path):
    unknown = 0
    quote = None
    in_pem = in_comment = False
    with open(path, encoding="utf-8", errors="replace") as f:
        for number, raw in enumerate(f, 1):
            line = raw.strip()
            if quote:
                unknown += report_unknown(path, number, line)
                if quote in re.sub(r"\\.", "", line):
                    quote = None
                continue
            if in_pem or "-----BEGIN " in line:
                first = not in_pem
                in_pem = "-----END " not in line
                if not first:
                    continue
            if in_comment or line.startswith("/*"):
                in_comment = "*/" not in line
                continue
            if not line or line.startswith(("#", "//", "*", "<?")):
                continue
            match = next(filter(None, (p.search(line) for p in ASSIGNMENTS)), None)
            include = INCLUDE.search(line)
            if include:
                print(f"{path}:{number}: 読み込み {include[1]}")
            elif match and is_key(match):
                print(f"{path}:{number}: {match['name']} [{describe(match['name'], match['value'])}]")
                quote = open_quote(match["value"])
                in_pem = in_pem and not quote
            elif re.search(r"\w", line):
                unknown += report_unknown(path, number, line)
    if unknown:
        print(f"{path}: 解釈できない行 {unknown} 件")


def main(paths):
    if not paths:
        print(__doc__)
        return 2
    status = 0
    for path in paths:
        try:
            scan(path)
        except OSError as e:
            print(f"{path}: 読めません（{type(e).__name__}）")
            status = 1
    return status


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
