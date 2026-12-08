// A 3270 operator console. TSO-ish, uppercase, unhurried.
const FACTS = [
  "CH IS A RESERVED WORD IN COBOL. SO ARE OFF, FD, DATA, RESULT, VALUE, LENGTH, POINTER, ADDRESS AND FUNCTION. THE COMPILER'S VARIABLE NAMES ARE A MAP OF EVERY ONE IT HIT.",
  "AN EVALUATE WHOSE ONLY BRANCH IS WHEN OTHER IS A SYNTAX ERROR IN GNUCOBOL. THE FUNCTION-POINTER DISPATCHER ALWAYS EMITS A 'WHEN 0' FOR NULL. EVERY TEST BROKE THE DAY IT WENT MISSING.",
  "COBOL COUNTS FROM ONE. EVERY C MEMORY ACCESS IS CC-MEM(ADDR + 1:LEN). THE + 1 IS LOAD-BEARING.",
  "A C POINTER HERE IS A BYTE OFFSET INTO ONE PIC X(67108864): A 64 MB STRING. NULL IS OFFSET 0, AND THE FIRST KILOBYTE IS KEPT EMPTY SO THAT NULL STAYS NULL.",
  "GNUCOBOL FOLDS '2 ** 63' INTO A SIGNED 64-BIT INTEGER AT COMPILE TIME AND GETS -9223372036854775808. WITH A VARIABLE EXPONENT IT IS EXACT. TRY: COMPUTE 2 ** 63",
  "BITWISE AND, OR AND XOR DO NOT EXIST FOR COBOL NUMBERS. COBOLC PUNS BOTH VALUES INTO 8-BYTE BUFFERS AND CALLS CBL_AND, A GNUCOBOL ROUTINE FOR BYTE STRINGS.",
  "FLOATING POINT IS IEEE 754, IMPLEMENTED IN INTEGER COBOL (RUNTIME/SOFTFLOAT.COB), BECAUSE GNUCOBOL'S FLOATS ARE DECIMAL AND 0.1 + 0.2 CAME OUT 2 ULP WRONG.",
  "COMPUTED GOTO (GCC'S &&LABEL) BECOMES GO TO ... DEPENDING ON: COBOL HAS HAD A COMPUTED GOTO SINCE BEFORE C EXISTED.",
  "SETJMP/LONGJMP: LONGJMP RAISES A FLAG, AND EVERY CALL IS FOLLOWED BY A CHECK THAT EITHER RESUMES AT THE RIGHT PARAGRAPH OR GOBACKS. ONLY IN MODULES THAT USE SETJMP.",
  "PROGRAM NAMES MAY BE 31 CHARACTERS WITH 'cobc -x' OR 63 WITH '-c -frelax-syntax-checks'. MUSL HAS A 57-CHARACTER FUNCTION NAME. GUESS WHICH WAS CHOSEN.",
  "LLVM PRINTS FLOAT CONSTANTS AS DOUBLE HEX BITS. 0x4049800000000000 IS 59.0F.",
  "DOOM'S COBOL IS 809 PROGRAMS AND 14,588 PARAGRAPHS. PUNCHED ON CARDS IT WOULD BE A STACK ABOUT 51 METRES TALL.",
  "THE CI CHECKS OUT A SHA-256 GIT REPOSITORY. OLDER VERSIONS OF ACTIONS/CHECKOUT CANNOT. THE COBOL WAS NOT THE HARD PART.",
  "LUA 5.4 RUNS ON COBOL AND PASSES 18 FILES OF ITS OWN TEST SUITE. IT TAKES 1.2 SECONDS TO SAY HELLO.",
];

function compute(expr) {
  // integers only, exactly, the way cobc does it with a variable exponent
  const toks = expr.replace(/\*\*/g, "^").match(/\d+|[-+*/^()]/g);
  if (!toks || toks.join("") !== expr.replace(/\*\*/g, "^").replace(/\s+/g, "")) throw new Error("syntax");
  let i = 0;
  const peek = () => toks[i], next = () => toks[i++];
  const atom = () => {
    const t = next();
    if (t === "(") { const v = sum(); if (next() !== ")") throw new Error("paren"); return v; }
    if (t === "-") return -atom();
    if (/^\d+$/.test(t)) return BigInt(t);
    throw new Error("syntax");
  };
  const pow = () => { const b = atom(); if (peek() === "^") { next(); const e = pow(); if (e < 0n || e > 4096n) throw new Error("range"); return b ** e; } return b; };
  const prod = () => { let v = pow(); while (peek() === "*" || peek() === "/") { const op = next(), r = pow(); if (op === "/" && r === 0n) throw new Error("zero"); v = op === "*" ? v * r : v / r; } return v; };
  const sum = () => { let v = prod(); while (peek() === "+" || peek() === "-") { const op = next(), r = prod(); v = op === "+" ? v + r : v - r; } return v; };
  const v = sum();
  if (i !== toks.length) throw new Error("syntax");
  return v;
}
const wrap64 = (v) => BigInt.asIntN(64, v);

export function initConsole(site) {
  const out = document.querySelector("#tube-out"), input = document.querySelector("#tube-in");
  const screen = document.querySelector("#tube-screen"), clock = document.querySelector("#tube-clock");
  if (!out) return;
  const esc = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;");
  const say = (s, cls) => { out.innerHTML += (cls ? `<span class="${cls}">${esc(s)}</span>` : esc(s)) + "\n"; screen.scrollTop = screen.scrollHeight; };
  const tick = () => { clock.textContent = new Date().toTimeString().slice(0, 8); };
  tick(); setInterval(tick, 1000);
  let factI = Math.floor(Math.random() * FACTS.length);
  const history = []; let hp = 0;

  say("IKJ56455I COBOLC LOGON IN PROGRESS AT " + new Date().toTimeString().slice(0, 8));
  say("ICH70001I GUEST    LAST ACCESS AT 00:00:00 ON TUESDAY, JANUARY 1, 1959");
  say("COBOLC OPERATOR CONSOLE. TYPE HELP FOR COMMANDS.", "hi");

  const goto = (id) => document.getElementById(id)?.scrollIntoView({ behavior: "smooth" });
  const cmds = {
    HELP: () => say([
      "COMMANDS:",
      "  WHY        WHAT IS THIS              STATUS     TEST RESULTS",
      "  FACT       A TRUE THING              HELLO      THE OUROBOROS SAYS HELLO",
      "  DOOM       GO TO DOOM                COMPILE    GO TO THE COMPILER",
      "  LISTCAT    LIST THE DATASETS         COMPUTE X  EXACT ARITHMETIC (TRY 2 ** 63)",
      "  DISPLAY X  PRINT X                   MOVE X TO Y",
      "  ENTERPRISE TOGGLE ENTERPRISE MODE    STOP RUN   END THE RUN",
      "  CLEAR      CLEAR THE SCREEN          SOURCE     THE GITHUB REPOSITORY",
    ].join("\n")),
    WHY: () => say("BECAUSE A C COMPILER THAT EMITS COBOL IS FUNNY, AND IT IS ONLY FUNNY IF IT WORKS. IT WORKS."),
    FACT: () => { say(FACTS[factI % FACTS.length]); factI++; },
    STATUS: () => {
      const d = site.data;
      if (!d) return say("STATUS UNAVAILABLE: DATA/SITE.JSON NOT LOADED.", "err");
      say(`TESTS: ${d.tests.c} C, ${d.tests.wasi} REAL-LIBC, ${d.tests.ouroboros} OUROBOROS, 1 DOOM. ALL EXIT 42.`);
      say(`TRANSLATOR: ${d.translator_lines.toLocaleString()} LINES OF COBOL. RUNTIME: ${d.runtime_lines.toLocaleString()} MORE.`);
      say(`BUILT FROM COMMIT ${String(d.commit).slice(0, 7).toUpperCase()} AT ${d.built.toUpperCase()}.`);
      say("MAXIMUM CONDITION CODE: 0042.", "hi");
    },
    HELLO: () => say(site.data?.hello_out || "HELLO FROM COBOL, VIA C, VIA COBOL. 6 * 7 = 000042", "hi"),
    DOOM: () => { say("MOUNTING VOLUME DOOM01..."); goto("doom"); },
    COMPILE: () => { say("ALLOCATING COMPILER..."); goto("compile"); },
    LISTCAT: () => say([
      "IDCAMS  LISTCAT LEVEL(COBOLC)",
      "  NONVSAM ---- COBOLC.PIPELINE.FIB        (PAGE 0002)",
      "  NONVSAM ---- COBOLC.COMPILER.LIVE       (PAGE 0003)",
      "  NONVSAM ---- COBOLC.DOOM.WAD            (BETWEEN PAGES)",
      "  NONVSAM ---- COBOLC.OUROBOROS           (PAGE 0004)",
      "  NONVSAM ---- COBOLC.BENCHMARKS          (PAGE 0005)",
      "  NONVSAM ---- COBOLC.INCIDENTS           (PAGE 0006)",
      "  NONVSAM ---- COBOLC.CARDS               (PAGE 0008)",
      "  NONVSAM ---- COBOLC.JOBLOG              (PAGE 0009)",
    ].join("\n")),
    SOURCE: () => { say("HTTPS://GITHUB.COM/ILADIN/COBOLC"); window.open("https://github.com/iladin/cobolc", "_blank", "noopener"); },
    CLEAR: () => { out.innerHTML = ""; },
    ENTERPRISE: () => { document.body.classList.toggle("enterprise"); say(document.body.classList.contains("enterprise") ? "ENTERPRISE MODE ON. SYNERGY ENABLED." : "ENTERPRISE MODE OFF."); },
    SUDO: () => say("SUDO IS NOT A COBOL VERB. YOU MAY SUBMIT A CHANGE REQUEST. TRY: PLEASE", "warn"),
    PLEASE: () => say("REQUEST QUEUED FOR THE NEXT BATCH WINDOW: SUNDAY, 02:00."),
    LS: () => say("IKJ56500I COMMAND LS NOT FOUND. DID YOU MEAN LISTCAT?", "warn"),
    DIR: () => cmds.LS(),
    VI: () => say("THE EDITOR IS ISPF. IT HAS BEEN OPEN SINCE 1974.", "warn"),
    VIM: () => cmds.VI(), EMACS: () => cmds.VI(), NANO: () => cmds.VI(),
    EXIT: () => say("LOGOFF IS NOT PERMITTED DURING THE BATCH WINDOW.", "warn"),
    LOGOFF: () => cmds.EXIT(),
    RUST: () => say("REWRITING IN RUST IS ON THE ROADMAP. THE ROADMAP IS WRITTEN IN COBOL."),
    42: () => say("THE ANSWER, AND THE EXIT STATUS OF EVERY TEST.", "hi"),
  };

  const cheat = (code) => {
    if (window.__doom && window.__doom.running()) {
      window.__doom.type(code.toLowerCase());
      say(`CHEAT ${code} SENT TO DOOM.`, "hi");
    } else say(`${code}: START DOOM FIRST. THEN COME BACK AND TYPE IT AGAIN.`, "warn");
  };

  const run = (raw) => {
    const line = raw.trim().toUpperCase();
    if (!line) return;
    say("READY> " + line);
    const m = line.match(/^COMPUTE\s+(.+)$/);
    if (m) {
      try {
        const v = compute(m[1]);
        say(`${v}`, "hi");
        if (/\*\*\s*\d+/.test(m[1]) && !/\(/.test(m[1]) && wrap64(v) !== v) say(`(GNUCOBOL, FOLDING THIS AT COMPILE TIME IN 64 BITS, WOULD HAVE SAID ${wrap64(v)}. SEE INC-0001.)`, "warn");
      } catch (e) { say(`IGYPA3001-S ${e.message === "zero" ? "DIVISION BY ZERO" : e.message === "range" ? "EXPONENT OUT OF RANGE" : "INVALID EXPRESSION"}.`, "err"); }
      return;
    }
    const mv = line.match(/^MOVE\s+(.+?)\s+TO\s+(.+?)\.?$/);
    if (mv) {
      if (mv[2] === "RETURN-CODE" && mv[1] === "42") return say("RETURN-CODE IS 42. THE TEST PASSES.", "hi");
      return say(`${mv[2]} NOW CONTAINS ${mv[1]}, TRUNCATED OR PADDED WITH SPACES AS ITS PICTURE REQUIRES.`);
    }
    const dp = line.match(/^DISPLAY\s+(.+?)\.?$/);
    if (dp) return say(dp[1].replace(/^"(.*)"$/, "$1"));
    if (/^STOP\s+RUN\.?$/.test(line)) {
      say("STOP RUN.", "hi");
      document.body.classList.add("stopped");
      setTimeout(() => { document.body.classList.remove("stopped"); say("IEF404I COBOLC - ENDED. RESTARTED BY OPERATOR."); }, 2500);
      return;
    }
    if (/^(IDDQD|IDKFA|IDCLIP|IDSPISPOPD|IDBEHOLD[VSIRAL]?)$/.test(line)) return cheat(line);
    const f = cmds[line];
    if (f) return f();
    say(`IKJ56500I COMMAND ${line.split(/\s+/)[0]} NOT FOUND`, "err");
  };

  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter") { history.push(input.value); hp = history.length; run(input.value); input.value = ""; }
    else if (e.key === "ArrowUp" && hp > 0) { input.value = history[--hp]; e.preventDefault(); }
    else if (e.key === "ArrowDown" && hp < history.length) { input.value = history[++hp] || ""; e.preventDefault(); }
  });
  screen.addEventListener("click", () => input.focus());
}
