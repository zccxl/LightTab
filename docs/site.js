const menuButton = document.querySelector(".toggle");
const topics = document.getElementById("topics");

function showMenu(open) {
  topics.classList.toggle("open", open);
  menuButton.setAttribute("aria-expanded", String(open));
}

menuButton.hidden = false;
menuButton.addEventListener("click", () => {
  const open = !topics.classList.contains("open");
  showMenu(open);
  if (open) topics.querySelector("a").focus();
});
document.addEventListener("focusin", event => {
  if (!topics.contains(event.target) && event.target !== menuButton) showMenu(false);
});
document.addEventListener("click", event => {
  if (!menuButton.contains(event.target)) showMenu(false);
});
document.addEventListener("keydown", event => {
  if (event.key === "Escape" && topics.classList.contains("open")) {
    showMenu(false);
    menuButton.focus();
  }
});

const language = document.querySelector(".language");
const alternate = language.href;
function updateLanguageLink() {
  language.href = alternate + location.hash;
}
updateLanguageLink();
window.addEventListener("hashchange", updateLanguageLink);

const demo = document.querySelector(".demo");
if (demo) {
  const choices = Array.from(demo.querySelectorAll("input"));
  const announcement = demo.querySelector("[aria-live]");

  function move(step) {
    const current = choices.findIndex(choice => choice.checked);
    const next = choices[(current + step + choices.length) % choices.length];
    next.checked = true;
    announcement.textContent = next.getAttribute("aria-label");
  }

  for (const button of demo.querySelectorAll("button")) {
    button.hidden = false;
    button.addEventListener("click", () => move(button.classList.contains("next") ? 1 : -1));
  }
}
