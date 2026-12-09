import { render } from "preact";
import "./theme.css";
import { App } from "./App";
import { pollState } from "./store";

render(<App />, document.getElementById("app")!);
void pollState();
