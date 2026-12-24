import { render } from "preact";
import "./theme.css";
import { App } from "./App";
import { tellClock } from "./clock";
import { pollState } from "./store";

tellClock();
render(<App />, document.getElementById("app")!);
void pollState();
