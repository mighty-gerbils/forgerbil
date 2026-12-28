"""Ours calls itself Forgerbil where Forgejo says its name (tools/names.sh). Whoever imports this reads by HTTP what ours says in Forgejo's words, so that the two can be compared;
`as_sent` is what really came. found-refusals.py asks for the names themselves."""
import http.client, re
OURS = b"https://git.cons.io/mighty-gerbils/forgerbil"      # where links about the program itself lead
LINKS = ((b'href="/-/help#which-version">Forgejo</a>', b'href="https://forgejo.org">Forgejo</a>'), (b'href="%s/src/branch/main/docs/README.md">Forgejo</a>' % OURS, b'href="https://forgejo.org">Forgejo</a>'), (OURS + b"/src/branch/main/docs/README.md", b"https://forgejo.org/docs/v17.0/"),
         (OURS + b"#a-container", b"https://forgejo.org/docs/v17.0/admin/installation/docker/"), (OURS + b"/releases", b"https://forgejo.org/releases/"))
DOCS = re.compile(rb"""https://forgejo\.org/docs/v17\.0/(?!user/api/authorized-)[^"'&<\s]*|(?:(?<=["';])|(?<= at ))/-/help(?:/[a-z0-9-]+)?(?:\#[a-z0-9-]+)?(?=["'&<])""")   # where Forgejo's pages lead to its manual ours lead to our own, in the server (docs-link in helpers.ss)
PROMISES = re.compile(rb'(?s)<div class="ui stackable middle very relaxed page grid">.*?(?=(?:</div>\s*){2}<footer class="page-footer")')   # what each promises on its first page, with its own links
TAB = re.compile(rb'\s*<a class="(?:active )?item" href="(?:/[^"/]+){2,3}/security">\s*<svg[^>]*\bocticon-shield".*?</a>', re.S)      # a repository's "Security": Forgejo has none
def alike(b):
    for x, y in ((b'name="author" content="Forgerbil: A forge in Gerbil Scheme"', 'name="author" content="Forgejo – Beyond coding. We forge."'.encode()), (b'placeholder="git.example.com"', b'placeholder="next.forgejo.org"'), (b'placeholder="https://git.example.com"', b'placeholder="https://next.forgejo.org"'), (b'value="A forge in Gerbil Scheme"', b'value="Beyond coding. We Forge."'), (b"A forge in Gerbil Scheme", b"Beyond coding. We forge."), (b"https://git.cons.io/mighty-gerbils/forgerbil/issues", b"https://codeberg.org/forgejo/forgejo/issues"), (b"Forgerbil", b"Forgejo")): b = b.replace(x, y)
    b = TAB.sub(b"", PROMISES.sub(b"", b))
    for x, y in LINKS: b = b.replace(x, y)
    b = DOCS.sub(b"THE-MANUAL", b)
    return re.sub(rb"(?<!mighty-gerbils/)forgerbil", b"forgejo", b)
if not hasattr(http.client.HTTPResponse, "as_sent"):
    http.client.HTTPResponse.as_sent = http.client.HTTPResponse.read
    http.client.HTTPResponse.read = lambda self, *a: alike(self.as_sent(*a))
