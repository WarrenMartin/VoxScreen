(() => {
  // 1. Theme toggle (dark default, optional light mode)
  const root = document.documentElement;
  const savedTheme = localStorage.getItem("vs-theme");
  if (savedTheme === "light" || savedTheme === "dark") {
    root.setAttribute("data-theme", savedTheme);
  }

  document.querySelectorAll("[data-theme-toggle]").forEach((btn) => {
    const syncLabel = () => {
      const isLight = root.getAttribute("data-theme") === "light";
      btn.textContent = isLight ? "🌙" : "☀️";
      btn.setAttribute("aria-label", isLight ? "Switch to dark theme" : "Switch to light theme");
    };
    syncLabel();
    btn.addEventListener("click", () => {
      const next = root.getAttribute("data-theme") === "light" ? "dark" : "light";
      root.setAttribute("data-theme", next);
      localStorage.setItem("vs-theme", next);
      syncLabel();
    });
  });

  // 2. Synchronized OS tabs (macOS / Windows)
  const applyOsTab = (os) => {
    document.querySelectorAll(".tabs[data-sync='os']").forEach((group) => {
      group.querySelectorAll(".tab-btn").forEach((b) => {
        b.classList.toggle("active", b.dataset.tab === os);
      });
      group.querySelectorAll(".tab-panel").forEach((p) => {
        p.classList.toggle("active", p.dataset.panel === os);
      });
    });
  };

  document.querySelectorAll(".tabs").forEach((group) => {
    group.querySelectorAll(".tab-btn").forEach((btn) => {
      btn.addEventListener("click", () => {
        const target = btn.dataset.tab;
        if (group.dataset.sync === "os") {
          localStorage.setItem("vs-os", target);
          applyOsTab(target);
        } else {
          group.querySelectorAll(".tab-btn").forEach((b) => b.classList.toggle("active", b === btn));
          group.querySelectorAll(".tab-panel").forEach((p) => {
            p.classList.toggle("active", p.dataset.panel === target);
          });
        }
      });
    });
  });

  // Auto-detect or restore OS preference for synced tabs
  const savedOs = localStorage.getItem("vs-os");
  if (savedOs === "macos" || savedOs === "windows") {
    applyOsTab(savedOs);
  } else if (navigator.userAgent && /Windows/i.test(navigator.userAgent)) {
    applyOsTab("windows");
  }

  // 3. Copy-to-clipboard buttons on all <pre> blocks
  document.querySelectorAll("pre").forEach((pre) => {
    if (pre.closest(".code-wrap")) return;
    const wrap = document.createElement("div");
    wrap.className = "code-wrap";
    pre.parentNode.insertBefore(wrap, pre);
    wrap.appendChild(pre);

    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "copy-btn";
    btn.textContent = "Copy";
    btn.addEventListener("click", async () => {
      const text = pre.innerText.trim();
      try {
        await navigator.clipboard.writeText(text);
        btn.textContent = "Copied!";
        btn.classList.add("copied");
        setTimeout(() => {
          btn.textContent = "Copy";
          btn.classList.remove("copied");
        }, 1600);
      } catch {
        btn.textContent = "Failed";
        setTimeout(() => (btn.textContent = "Copy"), 1400);
      }
    });
    wrap.appendChild(btn);
  });

  // 4. Docs sidebar mobile toggle
  const sidebar = document.querySelector(".docs-sidebar");
  const mobileBtn = document.querySelector("[data-sidebar-toggle]");
  if (sidebar && mobileBtn) {
    mobileBtn.addEventListener("click", () => {
      sidebar.classList.toggle("open");
    });
    sidebar.querySelectorAll("a").forEach((a) => {
      a.addEventListener("click", () => sidebar.classList.remove("open"));
    });
  }

  // 5. Docs sidebar search filter
  const searchInput = document.querySelector("#docs-search");
  if (searchInput && sidebar) {
    searchInput.addEventListener("input", () => {
      const q = searchInput.value.trim().toLowerCase();
      sidebar.querySelectorAll(".sidebar-group").forEach((grp) => {
        let visible = 0;
        grp.querySelectorAll("li").forEach((li) => {
          const text = li.textContent.toLowerCase();
          const show = !q || text.includes(q);
          li.style.display = show ? "" : "none";
          if (show) visible += 1;
        });
        grp.style.display = visible > 0 ? "" : "none";
      });
    });
  }

  // 6. Scrollspy for docs sidebar links
  const docSections = Array.from(document.querySelectorAll(".doc-section[id]"));
  const sidebarLinks = Array.from(document.querySelectorAll(".sidebar-list a[href^='#']"));
  if (docSections.length && sidebarLinks.length) {
    const setActive = (id) => {
      sidebarLinks.forEach((a) => {
        a.classList.toggle("active", a.getAttribute("href") === `#${id}`);
      });
    };

    const observer = new IntersectionObserver(
      (entries) => {
        const visible = entries
          .filter((e) => e.isIntersecting)
          .sort((a, b) => a.boundingClientRect.top - b.boundingClientRect.top);
        if (visible.length) {
          setActive(visible[0].target.id);
        }
      },
      { rootMargin: "-15% 0px -70% 0px", threshold: 0.01 }
    );
    docSections.forEach((s) => observer.observe(s));
  }

  // 7. Landing page interactive live dual audio meter preview
  const sysFill = document.querySelector("#demo-sys-fill");
  const sysPeak = document.querySelector("#demo-sys-peak");
  const micFill = document.querySelector("#demo-mic-fill");
  const micPeak = document.querySelector("#demo-mic-peak");
  const recBtn = document.querySelector("#demo-rec-btn");
  const timerEl = document.querySelector("#demo-timer");
  const statusBadge = document.querySelector("#demo-status-badge");

  if (sysFill && micFill && recBtn) {
    let isRec = false;
    let sec = 0;
    let sysP = 68;
    let micP = 58;

    recBtn.addEventListener("click", () => {
      isRec = !isRec;
      if (isRec) {
        sec = 0;
        recBtn.classList.add("recording");
        recBtn.innerHTML = "<span>⏹</span> Stop Recording Demo";
        if (statusBadge) statusBadge.textContent = "REC · 48 kHz";
      } else {
        recBtn.classList.remove("recording");
        recBtn.innerHTML = "<span>●</span> Start Recording";
        if (statusBadge) statusBadge.textContent = "READY · 60 FPS";
      }
    });

    setInterval(() => {
      const base = isRec ? 38 : 22;
      const sysLvl = Math.min(94, Math.max(8, base + Math.random() * 48));
      const micLvl = Math.min(92, Math.max(10, base - 4 + Math.random() * 52));
      sysP = sysLvl > sysP ? sysLvl : Math.max(sysLvl, sysP - 2.2);
      micP = micLvl > micP ? micLvl : Math.max(micLvl, micP - 2.2);

      sysFill.style.width = `${sysLvl.toFixed(1)}%`;
      sysPeak.style.left = `${Math.min(97, sysP).toFixed(1)}%`;
      micFill.style.width = `${micLvl.toFixed(1)}%`;
      micPeak.style.left = `${Math.min(97, micP).toFixed(1)}%`;
    }, 140);

    setInterval(() => {
      if (isRec && timerEl) {
        sec += 1;
        const mm = String(Math.floor(sec / 60)).padStart(2, "0");
        const ss = String(sec % 60).padStart(2, "0");
        timerEl.textContent = `● ${mm}:${ss} · .mp4 + .srt`;
      } else if (!isRec && timerEl) {
        timerEl.textContent = "Idle · Zero background mic";
      }
    }, 1000);
  }
})();
