// Mobile hamburger menu
const navToggle = document.querySelector(".nav-toggle");
const navLinks = document.querySelector(".nav-links");

if (navToggle && navLinks) {
  navToggle.addEventListener("click", () => {
    const isOpen = navLinks.classList.toggle("is-open");
    navToggle.setAttribute("aria-expanded", String(isOpen));
  });

  navLinks.querySelectorAll("a").forEach((link) => {
    link.addEventListener("click", () => {
      navLinks.classList.remove("is-open");
      navToggle.setAttribute("aria-expanded", "false");
    });
  });
}

// Carousel & Lightbox
const track = document.querySelector(".carousel-track");
const slides = Array.from(document.querySelectorAll(".carousel-slide"));
const dotsContainer = document.querySelector(".carousel-dots");
const prevBtn = document.querySelector(".carousel-prev");
const nextBtn = document.querySelector(".carousel-next");

let currentIndex = 0;

function goToSlide(index) {
  if (!track || slides.length === 0) return;
  currentIndex = (index + slides.length) % slides.length;
  slides[currentIndex].scrollIntoView({ behavior: "smooth", block: "nearest", inline: "center" });
  updateDots();
}

function updateDots() {
  if (!dotsContainer) return;
  dotsContainer.querySelectorAll(".carousel-dot").forEach((dot, i) => {
    dot.classList.toggle("is-active", i === currentIndex);
  });
}

if (dotsContainer && slides.length > 0) {
  slides.forEach((_, i) => {
    const dot = document.createElement("button");
    dot.type = "button";
    dot.className = "carousel-dot" + (i === 0 ? " is-active" : "");
    dot.setAttribute("aria-label", `Go to slide ${i + 1}`);
    dot.addEventListener("click", () => goToSlide(i));
    dotsContainer.appendChild(dot);
  });
}

prevBtn?.addEventListener("click", () => goToSlide(currentIndex - 1));
nextBtn?.addEventListener("click", () => goToSlide(currentIndex + 1));

if (track) {
  let scrollTimer;
  track.addEventListener("scroll", () => {
    clearTimeout(scrollTimer);
    scrollTimer = setTimeout(() => {
      const width = track.clientWidth;
      if (width > 0) {
        currentIndex = Math.round(track.scrollLeft / width);
        updateDots();
      }
    }, 60);
  });
}

// Lightbox
const lightbox = document.getElementById("lightbox");
const lightboxImg = document.getElementById("lightbox-img");
const lightboxClose = document.querySelector(".lightbox-close");
const lightboxPrev = document.querySelector(".lightbox-prev");
const lightboxNext = document.querySelector(".lightbox-next");

function openLightbox(index) {
  if (!lightbox || !lightboxImg) return;
  currentIndex = (index + slides.length) % slides.length;
  const slide = slides[currentIndex];
  const img = slide.querySelector("img");
  if (!img) return;
  lightboxImg.src = img.src;
  lightboxImg.alt = img.alt;
  lightbox.hidden = false;
  document.body.style.overflow = "hidden";
}

function closeLightbox() {
  if (!lightbox) return;
  lightbox.hidden = true;
  document.body.style.overflow = "";
}

slides.forEach((slide, i) => {
  slide.addEventListener("click", () => openLightbox(i));
});

lightboxClose?.addEventListener("click", closeLightbox);
lightboxPrev?.addEventListener("click", () => openLightbox(currentIndex - 1));
lightboxNext?.addEventListener("click", () => openLightbox(currentIndex + 1));

lightbox?.addEventListener("click", (e) => {
  if (e.target === lightbox) closeLightbox();
});

document.addEventListener("keydown", (e) => {
  if (!lightbox || lightbox.hidden) return;
  if (e.key === "Escape") closeLightbox();
  if (e.key === "ArrowLeft") openLightbox(currentIndex - 1);
  if (e.key === "ArrowRight") openLightbox(currentIndex + 1);
});
