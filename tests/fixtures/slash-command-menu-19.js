// Synthetic fixture modeled on the 19.x row layout (label span built in a helper,
// highlighted by a plain function call); no proprietary Claude bundle is included.
function highlight(text, query) {
  return jsx(HighlightedText, {text:text,query:query});
}
function skillRow(item, query, rtl) {
  let {shownLabel:shown=item.label,onThisComputer:local}=item,sub=item.subtitle,node=jsx("span",{dir:rtl?"ltr":void 0,className:"min-w-0 truncate",children:highlight(shown,query)});
  return jsx("div", {role:"menuitem",onClick:() => item.onAction(item.skillId),children:[node,sub]});
}
function row(item, query) {
  const skill = item.type === "skill";
  return skill ? skillRow(item, query, false) : jsx("div", {role:"menuitem",onClick:() => item.onAction(item.skillId),children:highlight(item.label,query)});
}
function Popup() { return null; }
export { Popup as SlashCommandMenuPopupBody };
