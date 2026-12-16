"""Structural frontend patches must tolerate renamed bundles and bindings."""
import importlib.util
import re
import shutil
import subprocess
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("runtime_patcher", ROOT / "scripts/patch_claude_zh_cn.py")
patcher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(patcher)


class FrontendRuntimeTests(unittest.TestCase):
    def setUp(self):
        fixture = ROOT / "tests/fixtures/frontend-locale"
        self.bundles = {file.name: file.read_text(encoding="utf-8") for file in fixture.glob("*.js")}
        self.profile = patcher.load_json(ROOT / "scripts/frontend-locale-patches.json")

    def overlays(self, bundles, language="zh-CN"):
        return patcher.frontend_locale_overlays(bundles, self.profile, language)

    def test_named_hook_export_and_regional_reapplication(self):
        output = self.overlays(self.bundles)
        runtime = patcher.FRONTEND_RUNTIME_FILE
        model = "model-menu-renamed.js"
        self.assertEqual(set(output), {model, runtime})
        self.assertIn('import {localeBridge as claudeZhUpstreamLocale} from "./locale-adapter.js";', output[model])
        self.assertIn('description=visible?claudeZhModelDescription(option.description,claudeZhModelLocale):void 0', output[model])
        updated = {**self.bundles, **output}
        self.assertEqual(self.overlays(updated), {})
        hong_kong = self.overlays(updated, "zh-HK")
        self.assertEqual(set(hong_kong), {runtime})
        self.assertIn('"gateway": "\\u7db2\\u95dc"', hong_kong[runtime])

    @unittest.skipUnless(shutil.which("node"), "Node is required to run the frontend runtime")
    def test_locale_switch_and_bootstrap_availability(self):
        runtime = self.overlays(self.bundles)[patcher.FRONTEND_RUNTIME_FILE]
        assertions = """
import assert from 'node:assert/strict';
const provider = 'gateway';
const model = ' 1.5 M CONTEXT WINDOW  ';
assert.equal(claudeZhProviderName('zh-Hans', provider, '旧译名'), '网关');
assert.equal(claudeZhProviderName('en-US', provider, '旧译名'), 'Gateway');
assert.equal(claudeZhProviderName('en-US', 'bedrock', 'Bedrock'), 'Bedrock');
assert.equal(claudeZhProfileProvider('zh-Hans', provider), '网关');
assert.equal(claudeZhProfileProvider('en-US', provider), provider);
assert.equal(claudeZhDeploymentName('zh-Hans', 'Custom Gateway', provider, () => 'Gateway'), 'Custom Gateway');
assert.equal(claudeZhModelDescription(model, 'zh-Hans'), ' 1.5 M 上下文窗口  ');
assert.equal(claudeZhModelDescription(model, 'en-US'), model);
assert.equal(claudeZhModelDescription('Custom 500K context window', 'zh-Hans'), 'Custom 500K context window');
const id = 'secret:18dg44a';
assert.equal(claudeZhBootstrapMessage('zh-Hans', id, 'Personal instructions'), '个人指令');
assert.equal(claudeZhBootstrapMessage('en-US', id, 'Personal instructions'), 'Personal instructions');
assert.equal(claudeZhBootstrapMessage('zh-Hans', 'secret:unknown', 'Original'), 'Original');
for (const value of [undefined, '', null, {preparsed:true}]) {
    assert.equal(claudeZhBootstrapMessage('zh-Hans', id, value), value);
}
const notice = '> Claude is using your browser on another computer.';
assert.equal(claudeZhHostNotice('zh-Hans', notice), '> Claude 正在另一台计算机上使用你的浏览器。');
assert.equal(claudeZhHostNotice('en-US', notice), notice);
assert.equal(claudeZhHostNotice('zh-Hans', '> Unknown notice'), '> Unknown notice');
assert.equal(claudeZhHostNotice('zh-Hans', undefined), undefined);
"""
        subprocess.run(["node", "--input-type=module"], input=runtime + assertions, encoding="utf-8", check=True)

    def test_windows_config_help_rule_matches_both_message_shapes(self):
        """Windows 配置帮助替换要同时匹配 18.x 的 id: 写法和 19.x 的第三参数写法。"""
        rule = next(r for r in self.profile["windowsRules"] if r["anchor"] == "fhfSHcFtZ1")
        regex = patcher.compile_frontend_locale_pattern(rule["pattern"])
        head = (
            "function ub(e){let $=J9(12),{help:t,onClose:n,className:r}=e,i=pT(),"
            "a=`relative rounded-e-md ${JQ().note}`,"
        )
        tail = ',c=G1($,5,gl(lT,{markdown:t.text,className:"x"}))'
        old = head + (
            'o=J1($,0,i)?K1($,0,i,$Q(i,"Close details",'
            '{defaultMessage:"Close details",id:"fhfSHcFtZ1"})):$[1]'
        ) + tail
        new = head + 'o=J1($,0,i)?K1($,0,i,$Q(i,"Close details","fhfSHcFtZ1")):$[1]' + tail
        for text in (old, new):
            with self.subTest(shape="id-key" if "id:" in text else "third-arg"):
                hits = list(regex.finditer(text))
                self.assertEqual(len(hits), 1)
                self.assertEqual(hits[0]["help"], "t")
                self.assertEqual(hits[0]["intl"], "i")

    def apply_rule(self, name, text):
        rule = next(rule for rule in self.profile["rules"] if rule["name"] == name)
        regex = patcher.compile_frontend_locale_pattern(rule["pattern"])
        hits = list(regex.finditer(text))
        self.assertEqual(len(hits), 1, f"{name} should match exactly once")
        match = hits[0]
        replacement = re.sub(r"@@(\w+)@@", lambda token: match[token[1]], rule["replacement"])
        return text[: match.start()] + replacement + text[match.end() :]

    def test_shared_rules_match_current_bundle_shapes(self):
        """19.99 的 $Q/y4/R_ 消息形态与组件改名后，四条共享规则仍应恰好命中一次。"""
        heading = (
            'function fo(e){let $=J9(38),{state:t,credentials:n,setField:r,fieldErrors:i,'
            'renderRow:a,description:o,action:s,clearedWithProvider:c}=e,l=pT(),'
            'u=t.inference?.provider,d=t.inference?.credential?.kind,'
            'f=N3($,0,d,u,r,e=>{if(e===u)return;r(lh,e);let t=Ht[e]??[],n=O8(e);'
            'n.length>0&&d&&!t.includes(d)&&r(io,n[0])}),p=N1($,4,r,e=>r(io,e)),'
            'm=J3($,6,i,l,u)?K3($,6,i,l,u,i[lh.id]??(u===void 0&&i[io.id]?'
            '$Q(l,"Required","Seanpxav9K"):void 0)):$[9],'
            'h=J1($,10,l)?K1($,10,l,l.formatMessage(lh.meta.title)):$[11],'
            'g=N1($,12,u,0)||($[13]=u===void 0?R_(gZ,'
            '"Choose a provider to configure how members sign in.","ziMrGliL/r"):'
            'y4(gZ,"{provider} settings","6plXhsFGvT",{provider:ur(u)})),_=m!==void 0}'
        )
        self.assertIn(
            '{provider:claudeZhProviderName(l.locale,u,ur(u))})',
            self.apply_rule("provider settings heading", heading),
        )

        picker = (
            'function uZ(e){return typeof e=="string"?hr[e]??String(e):'
            'R_(gZ,"Choose\\u2026","8tJfYE1sr+")}'
            'function QV(e){return gl(UZ,{value:e,icon:gl(L6,{provider:e,size:20}),'
            'description:Vo[e],children:hr[e]},e)}'
        )
        picker_out = self.apply_rule("provider picker", picker)
        self.assertIn(
            'typeof e=="string"?e==="gateway"?gl(claudeZhGatewayLabel,{}):hr[e]??String(e)',
            picker_out,
        )
        self.assertIn(
            'description:Vo[e],children:e==="gateway"?gl(claudeZhGatewayLabel,{}):hr[e]}',
            picker_out,
        )
        self.assertNotIn("claudeZhGatewayLabel()", picker_out)

        dialog = (
            'function cc(e,t){let n;try{n=jQ(En?.bootstrapStateStore?.getStateSync()?.login)}'
            'catch{return}if(!n)return;let r=n.provider==="gateway"?void 0:ur(n.provider)'
            '||void 0,i=t?.trim()||void 0,a=i??e.formatMessage(_S.unnamedInBody);return}'
        )
        self.assertIn(
            'let r=n.provider==="gateway"?void 0:'
            'claudeZhProviderName(e.locale,n.provider,ur(n.provider))||void 0,',
            self.apply_rule("organization dialog", dialog),
        )

        dropdown = (
            'function Cg(e){let $=J9(60),t=e.state,o=pT(),'
            'A=J2($,40,o,t.currentName)?I2($,40,$Q(o,"Select configuration: {name}",'
            '"WXKqGkVhYw",{name:t.currentName}),o,t.currentName):$[42],'
            'j=G1($,43,Se("span","max-w-[180px] truncate",t.currentName)),'
            'P=J1($,50,t)?K1($,50,t,t.entries.map(e=>{'
            'let n=e.id===t.currentId,r=e.id===t.appliedId;return gl(UV,'
            '{checkedRole:"radio",checked:n,onClick:()=>void t.switchTo(e.id),'
            'description:e.provider?`${e.provider}${e.note?` · ${e.note}`:""}`:null,'
            'descriptionLines:1,trailing:r?gl(fX,{variant:"success",'
            'children:R_(gZ,"applied","q47AaW/siS")}):void 0,children:e.name},e.id)})):$[51],'
            'F=N1($,52,P,0)}'
        )
        dropdown_out = self.apply_rule("configuration dropdown", dropdown)
        self.assertIn(
            'description:e.provider?`${claudeZhProfileProvider(o.locale,e.provider)}'
            '${e.note?` · ${e.note}`:""}`:null,',
            dropdown_out,
        )
        self.assertIn('e.id)})):$[51],F=N1($,52,P,0)}', dropdown_out)
        self.assertIn(
            'claudeZhProfileProvider(o.locale,e.provider)',
            self.apply_rule("configuration dropdown", dropdown.replace("$Q(", "fmt(")),
        )

    def test_19x_model_row_and_provider_table_rules(self):
        """19.x moved the model row description and provider names; both rules must hit once."""
        row = (
            'function Bp(e){let $=J9(28),{list:t,model:n,title:r,hint:i,digit:a}=e,'
            '{state:o,config:s,pick:c}=t,f=n.id===o.model,h=r||n.name,'
            'g=n.section==="overflow"||s?.showDescriptions===!1?null:n.description,'
            '_=N3($,3,n,h,g,0)||($[6]={...n,name:h,description:g});'
            'return gl(t1,{kind:"model",option:_,"data-model-id":n.id})}'
        )
        row_out = self.apply_rule("model description (19.x)", row)
        self.assertTrue(row_out.startswith(
            'function Bp(e){const claudeZhModelLocale=claudeZhReadLocale();let $=J9(28),'
        ))
        self.assertIn(
            '?null:claudeZhModelDescription(n.description,claudeZhModelLocale),_=N3(', row_out
        )

        table = (
            'var hr={gateway:"Gateway",anthropic:"Claude API",bedrock:"Bedrock",vertex:"Vertex AI"},'
            '$f=Object.keys(hr),ur=e=>e?hr[e]:"",Cx=e=>e==="gateway"?"":ur(e);'
        )
        self.assertIn(
            'ur=e=>e?claudeZhProviderName(globalThis.document?.documentElement.lang,e,hr[e]):"",',
            self.apply_rule("provider names (19.x)", table),
        )

    def test_host_notice_row_rule(self):
        """19.x Code transcripts show main-process host notices from local-command-stdout."""
        row = (
            'if(!/^<local-command-std(?:out|err)>/.test(t))continue;'
            'let o=t.match(/<local-command-stdout>([\\s\\S]*?)<\\/local-command-stdout>/)?.[1]?.trim();'
            'let s=t.match(/<local-command-stderr>([\\s\\S]*?)<\\/local-command-stderr>/)?.[1]?.trim()||o&&(k2(o)||o);'
            'if(s){let l=s==="<plan-usage/>",u=s==="<session-status/>";}'
        )
        self.assertIn(
            'let s=claudeZhHostNotice(globalThis.document?.documentElement.lang,'
            't.match(/<local-command-stderr>([\\s\\S]*?)<\\/local-command-stderr>/)?.[1]?.trim()'
            '||o&&(k2(o)||o));if(s){',
            self.apply_rule("host notice rows", row),
        )

    def test_missing_or_ambiguous_model_or_hook_keeps_original(self):
        model = "model-menu-renamed.js"
        hook = "locale-adapter.js"
        self.assertEqual(self.overlays({model: self.bundles[model]}), {})
        for changes in (
            {model: self.bundles[model].replace('"data-model-id"', '"data-other-id"')},
            {model: self.bundles[model] * 2},
            {hook: self.bundles[hook].replace("export{", "const exports={")},
        ):
            with self.subTest(changes=tuple(changes)):
                self.assertEqual(self.overlays({**self.bundles, **changes}), {})
