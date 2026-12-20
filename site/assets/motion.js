/* Azeroth Capital: what moves on the home, the addon and the app pages.
   Blocks rise once; --p (0 to 1) follows the scroll on the few elements
   that ask for it, and only while one is on screen; the cards' row gets its
   dots and arrows; the app's screenshot follows the step read; the film
   starts on a click and stops when scrolled away. Plain JavaScript, nothing
   from other sites; without it the page is the same, still. */
(function () {
  "use strict";
  var d = document, root = d.documentElement, IO = window.IntersectionObserver;
  var still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  function all(q, el) { return [].slice.call((el || d).querySelectorAll(q)); }
  if (!IO) { root.classList.remove("js"); return; }

  var rise = new IO(function (es) {
    es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add("in"); rise.unobserve(e.target); } });
  }, { rootMargin: "0px 0px -15% 0px" });
  all("[data-reveal]").forEach(function (el) { rise.observe(el); });

  // --p: through its pinned stretch ("pin"), or from the screen's foot to
  // 30% from its top ("enter").
  var seen = [], tick = 0;
  function set(el) {
    var r = el.getBoundingClientRect(), vh = innerHeight;
    var p = el.getAttribute("data-p") == "pin" ? -r.top / (r.height - el.firstElementChild.offsetHeight) : (vh - r.top) / (vh * 0.7);
    el.style.setProperty("--p", Math.max(0, Math.min(1, p)).toFixed(4));
  }
  function update() { tick = 0; seen.forEach(set); }
  function onScroll() { if (!tick) tick = requestAnimationFrame(update); }
  if (!still) {
    var watch = new IO(function (es) {
      es.forEach(function (e) {
        var i = seen.indexOf(e.target);
        if (e.isIntersecting && i < 0) seen.push(e.target);
        if (!e.isIntersecting && i >= 0) seen.splice(i, 1);
        set(e.target);
      });
      (seen.length ? addEventListener : removeEventListener)("scroll", onScroll, { passive: true });
    });
    all("[data-p]").forEach(function (el) { watch.observe(el); });
    addEventListener("resize", onScroll);
  }

  all("[data-rail]").forEach(function (rail) {
    var pill = rail.nextElementSibling, dots = pill.querySelector(".dots"), cards = all(".gcard", rail), btn = all("button", pill);
    cards.forEach(function () { dots.appendChild(d.createElement("i")); });
    function mark() {
      var x = rail.scrollLeft, w = rail.clientWidth;
      cards.forEach(function (c, i) {
        var mid = c.offsetLeft + c.offsetWidth / 2 - x;
        dots.children[i].className = mid > 0 && mid < w ? "on" : "";
      });
      btn[0].disabled = x < 2;
      btn[1].disabled = x > rail.scrollWidth - w - 2;
    }
    function go(n) { rail.scrollBy({ left: n * (cards[1].offsetLeft - cards[0].offsetLeft), behavior: still ? "auto" : "smooth" }); }
    btn[0].onclick = function () { go(-1); };
    btn[1].onclick = function () { go(1); };
    rail.addEventListener("scroll", mark, { passive: true });
    addEventListener("resize", mark);
    pill.hidden = false;
    mark();
  });

  var steps = all(".viewer .step"), pics = all(".viewer .stage img");
  var read = new IO(function (es) {
    es.forEach(function (e) {
      if (!e.isIntersecting) return;
      steps.forEach(function (s, i) {
        s.classList.toggle("on", s == e.target);
        pics[i].classList.toggle("on", s == e.target);
      });
    });
  }, { rootMargin: "-50% 0px -50% 0px" });
  steps.forEach(function (s) { read.observe(s); });

  var video = d.querySelector(".promo video"), play = d.querySelector(".promo .play");
  if (video) {
    if (play) {
      video.controls = false;
      play.hidden = false;
      play.onclick = function () { video.play(); };
      video.addEventListener("play", function () { play.hidden = true; video.controls = true; });
    }
    new IO(function (es) { if (!es[0].isIntersecting && !video.paused) video.pause(); }).observe(video);
  }
})();
