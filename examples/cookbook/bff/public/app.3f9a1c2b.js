// The front end of the recipe. It calls only the backend, with the session cookie.
const main = document.getElementById('notes');
const response = await fetch('/api/notes');
if (response.status === 401) {
  main.textContent = 'Sign in with POST /api/sign-in.';
} else {
  const notes = await response.json();
  main.textContent = notes.length === 0 ? 'No notes.' : notes.join(', ');
}
