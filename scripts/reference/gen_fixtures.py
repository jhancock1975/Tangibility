"""Writes PyTorch reference fixtures for the Swift engine parity tests.

A faithful copy of nanoGPT's GPT (same state_dict names) with the per-block
variations the Tangibility spec allows. For each variant it writes weights, inputs,
expected logits, loss and every parameter gradient to
Tests/TangibilityEngineTests/Fixtures/<name>.json.

    python3 -m venv .venv && .venv/bin/pip install -r requirements.txt
    .venv/bin/python gen_fixtures.py
"""
import json
import math
import pathlib

import torch
import torch.nn as nn
import torch.nn.functional as F

OUT = pathlib.Path(__file__).resolve().parents[2] / "Tests/TangibilityEngineTests/Fixtures"
VOCAB, T, B = 20, 16, 2
ACT = {"gelu": F.gelu, "relu": F.relu, "silu": F.silu}  # F.gelu is the exact erf form, like nn.GELU()


class LayerNorm(nn.Module):
    def __init__(self, n, bias):
        super().__init__()
        self.weight = nn.Parameter(torch.ones(n))
        self.bias = nn.Parameter(torch.zeros(n)) if bias else None

    def forward(self, x):
        return F.layer_norm(x, self.weight.shape, self.weight, self.bias, 1e-5)


class Attn(nn.Module):
    def __init__(self, C, n_head, bias):
        super().__init__()
        self.c_attn = nn.Linear(C, 3 * C, bias=bias)
        self.c_proj = nn.Linear(C, C, bias=bias)
        self.n_head, self.C = n_head, C

    def forward(self, x):
        b, t, c = x.shape
        q, k, v = self.c_attn(x).split(self.C, dim=2)
        q, k, v = (z.view(b, t, self.n_head, c // self.n_head).transpose(1, 2) for z in (q, k, v))
        att = (q @ k.transpose(-2, -1)) * (1.0 / math.sqrt(k.size(-1)))
        mask = torch.tril(torch.ones(t, t)).view(1, 1, t, t)
        att = att.masked_fill(mask == 0, float("-inf"))
        att = F.softmax(att, dim=-1)
        y = (att @ v).transpose(1, 2).contiguous().view(b, t, c)
        return self.c_proj(y)


class MLP(nn.Module):
    def __init__(self, C, mult, act, bias):
        super().__init__()
        self.c_fc = nn.Linear(C, mult * C, bias=bias)
        self.c_proj = nn.Linear(mult * C, C, bias=bias)
        self.act = ACT[act]

    def forward(self, x):
        return self.c_proj(self.act(self.c_fc(x)))


class Block(nn.Module):
    def __init__(self, C, bias, cfg):
        super().__init__()
        self.cfg = cfg
        self.ln_1 = LayerNorm(C, bias) if cfg["ln_1"] else None
        self.attn = Attn(C, cfg["n_head"], bias)
        self.ln_2 = LayerNorm(C, bias) if cfg["ln_2"] else None
        self.mlp = MLP(C, cfg["mult"], cfg["act"], bias)

    def forward(self, x):
        c = self.cfg
        ln = lambda m, z: m(z) if m is not None else z
        if c["norm"] == "pre":
            a = self.attn(ln(self.ln_1, x))
            x = x + a if c["residual_attn"] else a
            m = self.mlp(ln(self.ln_2, x))
            x = x + m if c["residual_mlp"] else m
        else:
            a = self.attn(x)
            x = ln(self.ln_1, x + a if c["residual_attn"] else a)
            m = self.mlp(x)
            x = ln(self.ln_2, x + m if c["residual_mlp"] else m)
        return x


class GPT(nn.Module):
    def __init__(self, cfg):
        super().__init__()
        C, bias = cfg["n_embd"], cfg["bias"]
        self.transformer = nn.ModuleDict(dict(
            wte=nn.Embedding(VOCAB, C), wpe=nn.Embedding(cfg["block_size"], C),
            h=nn.ModuleList([Block(C, bias, b) for b in cfg["blocks"]])))
        if cfg["ln_f"]:
            self.transformer["ln_f"] = LayerNorm(C, bias)
        self.lm_head = nn.Linear(C, VOCAB, bias=False)
        if cfg["tie"]:
            self.transformer.wte.weight = self.lm_head.weight

    def forward(self, idx, targets):
        t = idx.shape[1]
        x = self.transformer.wte(idx) + self.transformer.wpe(torch.arange(t))
        for blk in self.transformer.h:
            x = blk(x)
        if "ln_f" in self.transformer:
            x = self.transformer.ln_f(x)
        logits = self.lm_head(x)
        return logits, F.cross_entropy(logits.view(-1, VOCAB), targets.view(-1))


def block(**kw):
    d = dict(norm="pre", residual_attn=True, residual_mlp=True, ln_1=True, ln_2=True,
             n_head=2, mult=4, act="gelu")
    d.update(kw)
    return d


def cfg(blocks, **kw):
    d = dict(n_embd=32, block_size=16, bias=True, tie=True, ln_f=True, blocks=blocks)
    d.update(kw)
    return d


VARIANTS = {
    "base": cfg([block(), block()]),
    "post_relu": cfg([block(norm="post", act="relu"), block(norm="post", act="relu")]),
    "residual_off": cfg([block(residual_attn=False, ln_1=False), block(residual_mlp=False, ln_2=False)], ln_f=False),
    "nobias_untied_silu": cfg([block(act="silu", mult=2), block(act="silu", mult=2)], bias=False, tie=False),
    "mixed": cfg([block(n_head=1, mult=3), block(norm="post", n_head=4, act="relu")]),
}


def r7(x):
    return float(f"{x:.7g}")


def flat(t):
    return [r7(v) for v in t.detach().reshape(-1).tolist()]


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    for i, (name, c) in enumerate(VARIANTS.items()):
        torch.manual_seed(100 + i)
        model = GPT(c)
        with torch.no_grad():
            for pname, p in model.named_parameters():
                if pname.endswith("weight") and p.dim() == 1:
                    p.copy_(1 + 0.1 * torch.randn_like(p))
                elif p.dim() == 1:
                    p.copy_(0.1 * torch.randn_like(p))
                else:
                    p.copy_(0.2 * torch.randn_like(p))
                p.copy_(torch.tensor([r7(v) for v in p.reshape(-1).tolist()]).view_as(p))
        idx = torch.randint(0, VOCAB, (B, T))
        tgt = torch.randint(0, VOCAB, (B, T))
        logits, loss = model(idx, tgt)
        loss.backward()
        sd = model.state_dict()
        # With tied weights lm_head.weight is wte.weight; keep only the canonical copy.
        names = [n for n, _ in model.named_parameters()]
        params = {n: flat(sd[n]) for n in names}
        grads = {n: flat(p.grad) for n, p in model.named_parameters()}
        doc = dict(name=name, config=c, vocab=VOCAB, B=B, T=T,
                   ids=idx.reshape(-1).tolist(), targets=tgt.reshape(-1).tolist(),
                   params=params, logits=flat(logits), loss=r7(loss.item()), grads=grads)
        (OUT / f"{name}.json").write_text(json.dumps(doc, separators=(",", ":")))
        print(name, "loss", loss.item(), "params", sum(len(v) for v in params.values()))


if __name__ == "__main__":
    main()
