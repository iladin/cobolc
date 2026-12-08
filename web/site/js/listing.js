// Listings: sequence numbers in columns 1-6, as on a card, and a little bold.
const KW = /\b(IDENTIFICATION|DIVISION|PROGRAM-ID|DATA|WORKING-STORAGE|LOCAL-STORAGE|SECTION|PROCEDURE|MOVE|COMPUTE|CALL|GO TO|PERFORM|IF|ELSE|END-IF|EVALUATE|WHEN|END-EVALUATE|GOBACK|STOP RUN|TO|FROM|USING|COPY|SUBTRACT|ADD|RECURSIVE|END PROGRAM|define|ret|br|call|load|store|alloca|icmp|add|sub|label|return|int|if|static|void|unsigned|for|while)\b/g;
export function highlight(text, lang) {
  const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
  return text.split("\n").map((line, i) => {
    const seq = String((i + 1) * 100).padStart(6, "0");
    let body = esc(line);
    const cmt = lang === "cob" ? body.indexOf("*>") : lang === "ll" ? body.indexOf(";") : body.indexOf("//");
    let tail = "";
    if (cmt >= 0) { tail = `<span class="cm">${body.slice(cmt)}</span>`; body = body.slice(0, cmt); }
    body = body.replace(KW, '<span class="kw">$1</span>');
    return `<span class="sq">${seq} </span>${body}${tail}`;
  }).join("\n");
}

