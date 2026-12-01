import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { CardView, StackView } from "./components.tsx";

function cardHTML(c?: any, options: any = {}) {
	return renderToStaticMarkup(createElement(CardView, { card: c, options }));
}
function stackHTML(key?: any, cards?: any) {
	return renderToStaticMarkup(createElement(StackView, { stackKey: key, cards }));
}

export { cardHTML, stackHTML };
