/* Azeroth Capital — the motion of the presentation pages (the price pages
   stay still): blocks that rise into view, the
   hero screenshot that straightens as you scroll, a sentence lit word by
   word, counters, the video that plays while it is seen, and the story
   whose picture changes with the step you read. Plain JavaScript, nothing
   from other sites; without it (or with reduced motion) the page is the
   same, still. */
(function () {
  "use strict";
  var root = document.documentElement;
  var still = window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (still) root.classList.add("still");

  // ---------------------------------------------------------- rising blocks
  var reveal = document.querySelectorAll("[data-reveal]");
  if ("IntersectionObserver" in window && !still) {
    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (!e.isIntersecting) return;
        var el = e.target;
        el.classList.add("in");
        io.unobserve(el);
        // Once in place, the block is itself again (its own hover).
        var d = parseFloat(el.style.getPropertyValue("--d")) || 0;
        window.setTimeout(function () { el.removeAttribute("data-reveal"); el.classList.remove("in"); }, 1300 + d * 90);
      });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.12 });
    reveal.forEach(function (el) { io.observe(el); });
  } else {
    reveal.forEach(function (el) { el.classList.add("in"); });
  }

  // ---------------------------------------------------------- scroll-linked
  // Each [data-scroll] element gets --p, from 0 (just entering) to 1 (in
  // place); the stylesheet turns it into a tilt, a scale, a light.
  var linked = Array.prototype.slice.call(document.querySelectorAll("[data-scroll]"));
  var words = Array.prototype.slice.call(document.querySelectorAll(".statement .sw"));
  var statement = document.querySelector(".statement");
  function clamp(v) { return v < 0 ? 0 : v > 1 ? 1 : v; }
  function progress(el, start, span) {
    var r = el.getBoundingClientRect(), vh = window.innerHeight || 800;
    return clamp((vh * start - r.top) / (vh * span));
  }
  var ticking = false;
  function update() {
    ticking = false;
    linked.forEach(function (el) {
      var kind = el.getAttribute("data-scroll");
      var p = kind === "hero" ? progress(el, 0.92, 0.62) : progress(el, 1.0, 0.55);
      el.style.setProperty("--p", still ? 1 : p.toFixed(4));
    });
    if (statement && words.length) {
      var p = still ? 1 : progress(statement, 0.85, 0.75);
      var lit = Math.round(p * words.length * 1.08);
      for (var i = 0; i < words.length; i++) words[i].classList.toggle("lit", i < lit);
    }
  }
  function onScroll() { if (!ticking) { ticking = true; window.requestAnimationFrame(update); } }
  window.addEventListener("scroll", onScroll, { passive: true });
  window.addEventListener("resize", onScroll);
  update();

  // ---------------------------------------------------------- counters
  // Thousands as the page writes them (5,977 / 5.977), not the browser's.
  function format(n) { return String(n).replace(/\B(?=(\d{3})+(?!\d))/g, root.lang === "it" ? "." : ","); }
  var counters = document.querySelectorAll("[data-count]");
  function count(el) {
    var target = parseInt(el.getAttribute("data-count"), 10) || 0;
    if (still) { el.textContent = format(target); return; }
    var t0 = null, dur = 1600;
    function step(t) {
      if (t0 === null) t0 = t;
      var x = Math.min(1, (t - t0) / dur), e = x === 1 ? 1 : 1 - Math.pow(2, -10 * x);
      el.textContent = format(Math.round(target * e));
      if (x < 1) window.requestAnimationFrame(step);
    }
    window.requestAnimationFrame(step);
  }
  if ("IntersectionObserver" in window) {
    var co = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) { if (e.isIntersecting) { count(e.target); co.unobserve(e.target); } });
    }, { threshold: 0.6 });
    counters.forEach(function (el) { el.textContent = "0"; co.observe(el); });
  }

  // ---------------------------------------------------------- the video
  var video = document.querySelector(".promo video");
  if (video && "IntersectionObserver" in window) {
    var paused = false, auto = false;
    video.addEventListener("pause", function () { if (!video.dataset.auto) paused = true; });
    // Started by the visitor (the player's own button), not by the page
    // while it is in view: with its sound.
    video.addEventListener("play", function () {
      if (!auto && video.muted) video.muted = false;
      paused = false;
    });
    var vo = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (e.isIntersecting && e.intersectionRatio >= 0.55 && !paused && !still) {
          auto = true;
          var p = video.play();
          if (p && p.then) p.then(function () { auto = false; }, function () { auto = false; });
          else auto = false;
        } else if (!e.isIntersecting || e.intersectionRatio < 0.3) {
          video.dataset.auto = "1";
          video.pause();
          delete video.dataset.auto;
        }
      });
    }, { threshold: [0, 0.3, 0.55, 1] });
    vo.observe(video);
    var sound = document.querySelector(".promo .sound");
    if (sound) {
      sound.hidden = false;
      sound.addEventListener("click", function () {
        video.muted = !video.muted;
        if (!video.muted) { paused = false; var p = video.play(); if (p && p.catch) p.catch(function () {}); }
        sound.classList.toggle("on", !video.muted);
        sound.setAttribute("aria-pressed", video.muted ? "false" : "true");
      });
      video.addEventListener("volumechange", function () {
        sound.classList.toggle("on", !video.muted);
        sound.setAttribute("aria-pressed", video.muted ? "false" : "true");
      });
    }
  }

  // ---------------------------------------------------------- the story
  var steps = document.querySelectorAll(".story-step");
  var pics = document.querySelectorAll(".story-frame [data-i]");
  function show(i) {
    steps.forEach(function (s) { s.classList.toggle("on", s.getAttribute("data-step") === i); });
    pics.forEach(function (p) { p.classList.toggle("on", p.getAttribute("data-i") === i); });
  }
  if (steps.length && "IntersectionObserver" in window) {
    var so = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) { if (e.isIntersecting) show(e.target.getAttribute("data-step")); });
    }, { rootMargin: "-45% 0px -45% 0px", threshold: 0 });
    steps.forEach(function (s) { so.observe(s); });
  }
})();
