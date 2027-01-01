/// The one script that runs in an ebook's pages: it lays the chapter out as columns, each a page wide, and says which spot of the
/// text stands where. It lives in a world of its own, where the book's own scripts could not reach it, and those never run.
///
/// A spot is a number of letters, counted as `EbookText` counts them: no spaces, and a picture as one.
enum EbookScript {
    static let source = #"""
    (() => {
      const root = document.documentElement, spaces = /[ \t\n\r\f]+/g;
      const spots = [];
      let total = 0, pitch = 1, end = null;

      const walker = document.createTreeWalker(document.body ?? root, NodeFilter.SHOW_ELEMENT | NodeFilter.SHOW_TEXT | NodeFilter.SHOW_CDATA_SECTION, node => {
        if (node.nodeType !== 1) return NodeFilter.FILTER_ACCEPT;
        const name = node.localName.toLowerCase();
        if (name === "script" || name === "style") return NodeFilter.FILTER_REJECT;
        if (name === "svg") { add(node, 1, true); return NodeFilter.FILTER_REJECT; }
        return name === "img" ? NodeFilter.FILTER_ACCEPT : NodeFilter.FILTER_SKIP;
      });
      function add(node, count, isPicture) {
        if (count > 0) spots.push({ node, start: total, count, isPicture });
        total += count;
      }
      while (walker.nextNode()) {
        const node = walker.currentNode;
        if (node.nodeType === 1) add(node, 1, true); else add(node, node.data.replace(spaces, "").length, false);
      }

      for (const old of document.querySelectorAll("meta[name=viewport]")) old.remove();
      const head = document.head ?? root;
      function make(name, place) {
        const made = document.createElementNS("http://www.w3.org/1999/xhtml", name);
        if (place === "first") head.prepend(made); else head.append(made);
        return made;
      }
      const viewport = make("meta");
      viewport.setAttribute("name", "viewport");
      viewport.setAttribute("content", "width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no");
      const usual = make("style", "first"), strict = make("style");

      function set(node, styles) { for (const [name, value] of Object.entries(styles)) node.style.setProperty(name, value, "important"); }

      // Where in the node's own text its letter stands.
      function index(spot, letter) {
        if (!spot.letters) {
          spot.letters = [];
          const text = spot.node.data;
          for (let i = 0; i < text.length; i++) if (!" \t\n\r\f".includes(text[i])) spot.letters.push(i);
        }
        return spot.letters[letter];
      }
      function box(spot, letter) {
        if (spot.isPicture) return spot.node.getClientRects()[0];
        const range = document.createRange(), at = index(spot, letter);
        range.setStart(spot.node, at);
        range.setEnd(spot.node, at + 1);
        return range.getClientRects()[0];
      }
      // Nothing for a letter that isn't shown.
      function column(spot, letter) {
        const place = box(spot, letter);
        return place ? Math.max(0, Math.floor((place.left - root.getBoundingClientRect().left + 1) / pitch)) : null;
      }
      // The first number for which it is so; what is so once stays so.
      function first(count, isSo) {
        let low = 0, high = count;
        while (low < high) {
          const middle = (low + high) >> 1;
          if (isSo(middle)) high = middle; else low = middle + 1;
        }
        return low;
      }
      // Columns follow the text. What is not shown counts with what comes after it.
      function reaches(at, wanted) {
        for (; at < spots.length; at++) {
          const found = column(spots[at], spots[at].count - 1);
          if (found !== null) return found >= wanted;
        }
        return true;
      }
      function columnOf(letter) {
        for (let at = first(spots.length, i => spots[i].start + spots[i].count > letter); at < spots.length; at++) {
          const found = column(spots[at], Math.max(0, letter - spots[at].start));
          if (found !== null) return found;
        }
        return null;
      }
      function letterAt(wanted) {
        if (wanted <= 0) return 0;
        const at = first(spots.length, i => reaches(i, wanted)), spot = spots[at];
        if (!spot) return Math.max(0, total - 1);
        return spot.start + Math.min(spot.count - 1, first(spot.count, i => (column(spot, i) ?? wanted) >= wanted));
      }
      // The first spot in or after what has this name.
      function letterOf(name) {
        const marked = document.getElementById(name) ?? document.getElementsByName(name)[0];
        if (!marked) return null;
        const at = first(spots.length, i => (marked.compareDocumentPosition(spots[i].node) & Node.DOCUMENT_POSITION_FOLLOWING) !== 0 || marked === spots[i].node);
        return spots[at]?.start ?? Math.max(0, total - 1);
      }

      globalThis.reader = {
        async lay(look, goal) {
          const { width, height, perScreen, margin, top, bottom, zoom } = look;
          pitch = width / perScreen;
          usual.textContent = look.usual;
          strict.textContent = look.strict;
          end?.remove();
          set(root, {
            "box-sizing": "border-box", width: `${width}px`, height: `${height}px`, "min-height": "0", "max-height": "none", "max-width": "none", "min-width": "0",
            margin: "0", padding: `${top}px ${margin}px ${bottom}px`, border: "0", display: "block", position: "static", float: "none", overflow: "visible", transform: "none",
            "column-count": String(perScreen), "column-width": `${pitch - 2 * margin}px`, "column-gap": `${2 * margin}px`, "column-fill": "auto", "column-rule": "0",
            "font-size": "16px", "writing-mode": "horizontal-tb", direction: "ltr",
          });
          if (document.body) set(document.body, {
            margin: "0", padding: "0", border: "0", width: "auto", height: "auto", "min-height": "0", "max-height": "none", "max-width": "none", "min-width": "0",
            display: "block", position: "static", float: "none", overflow: "visible", transform: "none", columns: "auto", zoom: String(zoom),
          });
          // Fonts are fetched once the text that wants them is laid out.
          root.getBoundingClientRect();
          await document.fonts.ready;

          const wide = document.scrollingElement.scrollWidth;
          let columns = Math.ceil((wide - 2) / pitch);
          if (wide <= width + 1) columns = Math.min(columns, (columnOf(Math.max(0, total - 1)) ?? 0) + 1);
          columns = Math.max(1, columns);
          const screens = Math.ceil(columns / perScreen);
          // The last screen is as wide as the others, or it could not be scrolled to.
          end = document.createElementNS("http://www.w3.org/1999/xhtml", "div");
          set(end, { position: "absolute", top: "0", left: `${screens * width - 1}px`, width: "1px", height: "1px", margin: "0", padding: "0", visibility: "hidden" });
          root.append(end);

          let letter = goal.letter ?? null, at = 0;
          if (goal.mark != null) letter = letterOf(goal.mark) ?? 0;
          // The file may have changed since the spot was kept.
          if (letter !== null) letter = Math.max(0, Math.min(letter, total - 1));
          if (goal.isEnd) at = columns - 1; else if (letter > 0) at = columnOf(letter) ?? 0;
          at = Math.min(at, columns - 1);
          at -= at % perScreen;
          window.scrollTo(at / perScreen * width, 0);
          const marks = {};
          for (const name of look.marks) { const found = letterOf(name); if (found !== null) marks[name] = found; }
          return { columns, column: at, letter: letter ?? letterAt(at), marks };
        },
        letterAt,
        scroll(screen, isMoving) { window.scrollTo({ left: screen * window.innerWidth, top: 0, behavior: isMoving ? "smooth" : "instant" }); },
        isLink(x, y) { return !!document.elementFromPoint(x, y)?.closest("a"); },
        highlight(letter, length) {
          CSS.highlights.delete("found");
          if (length <= 0) return;
          const from = spots.find(s => s.start + s.count > letter), to = spots.find(s => s.start + s.count > letter + length - 1);
          if (!from || !to || from.isPicture || to.isPicture) return;
          const range = document.createRange();
          range.setStart(from.node, index(from, letter - from.start));
          range.setEnd(to.node, index(to, letter + length - 1 - to.start) + 1);
          CSS.highlights.set("found", new Highlight(range));
        },
      };
    })();
    """#
}
