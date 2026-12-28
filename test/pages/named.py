"""Ours calls itself Forgerbil where Forgejo says its name (tools/names.sh). Whoever imports this reads by HTTP what ours says in Forgejo's words, so that the two can be compared;
`as_sent` is what really came. found-refusals.py asks for the names themselves."""
import http.client, re
PROMISES = re.compile(rb'(?s)<div class="ui stackable middle very relaxed page grid">.*?(?=(?:</div>\s*){2}<footer class="page-footer")')   # what Forgejo promises on its first page: ours says none of it
def alike(b):
    for x, y in ((b'name="author" content="Forgerbil: A forge in Gerbil Scheme"', 'name="author" content="Forgejo – Beyond coding. We forge."'.encode()), (b'placeholder="git.example.com"', b'placeholder="next.forgejo.org"'), (b'placeholder="https://git.example.com"', b'placeholder="https://next.forgejo.org"'), (b'value="A forge in Gerbil Scheme"', b'value="Beyond coding. We Forge."'), (b"A forge in Gerbil Scheme", b"Beyond coding. We forge."), (b"https://git.cons.io/mighty-gerbils/forgerbil/issues", b"https://codeberg.org/forgejo/forgejo/issues"), (b"Forgerbil", b"Forgejo")): b = b.replace(x, y)
    return PROMISES.sub(b"", re.sub(rb"(?<!mighty-gerbils/)forgerbil", b"forgejo", b))
if not hasattr(http.client.HTTPResponse, "as_sent"):
    http.client.HTTPResponse.as_sent = http.client.HTTPResponse.read
    http.client.HTTPResponse.read = lambda self, *a: alike(self.as_sent(*a))
