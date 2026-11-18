// Renderiza las cards desde demos.json (solo textContent: nada de innerHTML).
(async () => {
  const root = document.getElementById("cards");
  try {
    const res = await fetch("/demos/demos.json", { cache: "no-cache" });
    const demos = await res.json();
    for (const d of demos) {
      const a = document.createElement("a");
      a.className = "card";
      a.href = d.path;

      const h = document.createElement("h2");
      h.textContent = d.name;
      const p = document.createElement("p");
      p.textContent = d.desc;
      a.append(h, p);

      if (d.status) {
        const s = document.createElement("span");
        s.className = "status";
        s.textContent = d.status;
        a.append(s);
      }
      if (Array.isArray(d.tags)) {
        const t = document.createElement("div");
        t.className = "tags";
        for (const tag of d.tags) {
          const sp = document.createElement("span");
          sp.className = "tag";
          sp.textContent = tag;
          t.append(sp);
        }
        a.append(t);
      }
      root.append(a);
    }
  } catch {
    root.textContent = "No se pudo cargar la lista de demos.";
  }
})();
