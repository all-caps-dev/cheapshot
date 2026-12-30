# Cheapturn

Cheapturn reads images, PDFs and recordings on your Mac and gives an AI agent the text, with secrets hidden, instead of the picture. Formerly named cheapshot.

## Language

**Turn**:
One message you send to an agent, after which it reads the whole conversation again. Every image still in the conversation is counted again on each turn.
_Avoid_: Request, enter, round

**Image tokens**:
What a picture would have cost if the agent had read it as an image.
_Avoid_: Tokens (alone), vision tokens

**Saving**:
The image tokens a read avoided, minus the text tokens it used instead. It covers images and PDFs only, never someone's whole AI bill.
_Avoid_: Cost cut, bill saving

**Ledger**:
The record, kept on your Mac, of every read and its saving.
_Avoid_: Log, history, stats

**Redaction**:
Replacing a secret in text with a label that names its kind, such as `[EMAIL]`.
_Avoid_: Masking (for text), scrubbing, sanitizing

**Masked copy**:
A copy of an image with every secret the rules found covered by a redaction bar.
_Avoid_: Redacted image, safe image

**Redaction bar**:
The solid black block that covers a secret in a masked copy.
_Avoid_: Black box, blur

**Original**:
The image as it was, with nothing hidden.
_Avoid_: Raw, pixels

**Leak**:
A secret that reaches the agent because redaction or masking missed it.
_Avoid_: Miss, hole, bypass

**Redaction switch**:
The one setting that turns redaction off or on everywhere at once.
_Avoid_: Raw mode, passthrough

**Supported**:
An app where pasted and dragged images are proven to reach the agent as redacted text.
_Avoid_: Works with, compatible

**Experimental**:
An app where some ways of sharing an image are handled and others may still send the original.
_Avoid_: Beta, partial
