Quire showcase
==============

CommonMark looks simple until you read the **652 examples** in the spec. A few of the
corners quire gets right, all rendered by this very document:

## Emphasis is a stack machine

* `*foo**bar**baz*` → *foo**bar**baz*  (rule of 3 keeps it nested)
* `**foo*bar*baz**` → **foo*bar*baz**
* `_foo_bar_` → _foo_bar_  (intraword `_` never closes)
* `*(*foo*)*` → *(*foo*)*
* `x*€*` → x*€*  (no emphasis: since spec 0.31 symbols like € count as punctuation)

## Links resolve late

[Reference links][spec] can be defined *after* use, labels are case-folded
([SPEC] works too, and so does [ẞ][]), and a link may never contain another link:
[outer [inner](/i)](/o).

> Block quotes can hold lists
> 1. and this one is *loose*
> 2. because item 2
>
>    contains a blank line between its blocks
>
>    ```java
>    var html = Main.toHtml("*hi*");
>    ```

Hard line break with two trailing spaces  
or a backslash\
and entities: &copy; &frac34; &#x1F600; — autolinks: <https://commonmark.org>.

| tables are not CommonMark | so this stays a paragraph |

[spec]: https://spec.commonmark.org/0.31.2/ "The CommonMark Spec"
[SS]: https://en.wikipedia.org/wiki/%C3%9F "ẞ case-folds to SS"
