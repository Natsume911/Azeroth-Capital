/* Azeroth Capital: the desktop app's page. The video starts only when the
   visitor presses play, and stops by itself once it is scrolled out of
   view. Plain JavaScript, nothing from other sites; without it the page is
   the same. */
(function () {
  "use strict";
  var video = document.querySelector(".promo video");
  if (!video || !("IntersectionObserver" in window)) return;
  new IntersectionObserver(function (entries) {
    entries.forEach(function (e) {
      if (!e.isIntersecting && !video.paused) video.pause();
    });
  }, { threshold: 0 }).observe(video);
})();
