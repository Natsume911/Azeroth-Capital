// A file's text, as Vite gives it for `?raw` (the illustrations).
declare module "*.svg?raw" {
  const text: string;
  export default text;
}
