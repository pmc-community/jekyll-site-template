# Summary

A card is a great way to emphasise a piece of information and provide also relevant visual experience with images as well as references to more detailed sources (internal or external), while a card gallery is a great way to list elements of the same type (such as projects or categories). This component is designed to allow including cards and card galleries into your documents. A card is made of an image header, a title, some content and a footer with links to more detailed sources.

As many other Docaroo components, card supports embedding external content through other docaroo components. This a very powerful way of creating cards but should be used with care since cards should have a very short and relevant content. The next examples shows how to create cards with other Docaroo components.

Cards can be included as single items or in galleries of cards. As much as possible avoid using single simple cards. Use them only when you want to break the monotony of a text or to emphasise something really important. Try to use cards with aside content or galleries of cards

The size of the cards is based on the best practice in creating components able to ensure both readability and good visual effects. However, the card settings can be modified as per your preferences by changing the default values in `_data/buildConfig` file.

```yml
card:
    cardWidth: "14rem"
    cardImgHeight: "8rem"
    cardImgText: "0.775rem"
```

These are global settings. Changing them will affect all cards used in your documents

The default size of the card is optimised for best readability and for using aside content with cards. If the `width` of the card is decreased, there is no impact on the alignment of the card and of its aside content, but the card may become to narrow, thus affecting its own visual aspect and readability. Increasing the card width may lead to overlapping between the card and its aside content, thus making the document unreadable. For large card widths it may become impossible to use aside content anymore. Remember, changing the card settings affects all the cards from the documentation. When doing such changes **always test the appearance of all cards before publishing the documentation**.

We recommend to use `rem` as the unit for card settings

The card width can be increased up to `20rem` while keeping the same aspect ratio between the card and its aside content. or it can be set to `100%` to fill in the whole available space. Note that a card without aside content and having the width set to 100% will fill the whole viewport (page) width.

# Simple card

Adding simple cards is easy, only add the code shown below. However, as visual effect on a page, a simple card in a document section may not look quite well and can unbalance the aspect of the document. For this reason we added the option to put some aside content near to the card. This aside content can be simple text or build from other Docaroo components as the next example illustrates. If `contentAside` parameter is not set, the card is rendered as single element in the middle of its section, all further content will be rendered under the card and the space around the card will remain empty.

Note that the aside content will be shown under the card on narrow screens (mobile devices) and, normally, stays hidden until made visible using the small icon button on the right of the card title.

Tip

Avoid large texts in cards content. Best experience is achieved when the card content has less than 6 rows, ideally 3-4 rows. When you need more content related to a card, better use cards with aside content as will be shown below.

## Example

Here is an example of a card with aside content. First, define the buttons to be rendered in the card footer. Second, create the card content and the card aside content as external files. Note that you can use any other Docaroo components to create these pieces of content. The code to include the card into a document is:

```javascript
{% capture buttons %}
    type=link|outline=true|border=true|text=Galleries|href="/components/image/#id_image_gallery"|newTab=true,
    type=link|border=false|text=Content|href="/content/ec/#id_import_external_repo_content"|newTab=true
{% endcapture %}

{% include elements/card.html 
    img="partials/media/joy-s.png"
    title="Docaroo card"
    file="partials/external-content-demo/card-content-demo.md"
    contentAside="partials/external-content-demo/card-content-aside-demo.md"
    buttons=buttons
%}
```

Tip

Best experience is achieved when using images with transparent background in cards

`CARD WITH ASIDE CONTENT`

 Docaroo card

This is a card with aside content made of three Docaroo components: `external content`, `image gallery` and `link buttons group`.

 Galleries

 Content

Innohub Support Center

**Innohub Support Center** is the single point of contact for notifying us about the issues that you experience when using our services.

Image 1
_Image 1_

Image 2
_Image 2_

Image 3
_Image 3_

 Internal link

 External link

 Other external

`END CARD WITH ASIDE CONTENT`

Tip

As much as possible avoid using cards without link button(s) in the footer. Apart from the purpose of focusing on short conclusions, the links to more detailed information which can be provided in the card footer are also important for the overall user experience

## Parameters

- `img`: path to the image to be the rendered in the card header
- `title`: the card title
- `file`: path to the file for the content of the card
- `contentAside`: path to the file for the aside content. Will be ignored when for card galleries
- `buttons`: the link buttons to be rendered in the footer of the card

# Card gallery

Card gallery is a great way to list elements of the same type (such as projects or categories). The cards in card galleries does not accept `aside content`, thus we recommend to use link buttons to more detailed information or links inside the card text. Card galleries are always rendered on a single row with horizontal scroll on narrow screens (mobile devices). On desktop (large screens) card galleries are rendered based on `oneRow` parameter, on one row with horizontal scroll or in rows of three cards.

Building the card galleries is a bit more complex because it is necessary to define each card. It works as shown next. The following example build a card gallery made of 4 cards, having different link buttons configuration.

First, define the link buttons for each card:

```javascript
{% capture b1 %}
    type=link|outline=true|border=true|text=Galleries|href="/components/image/#id_image_gallery"|newTab=true,
    type=link|border=false|text=Content|href="/content/ec/#id_import_external_repo_content"|newTab=true
{% endcapture %}

{% capture b3 %}
    type=link|outline=true|border=true|text=Intro|href="/components/intro/"|newTab=true
{% endcapture %}

{% capture b4 %}
    type=primary|outline=false|border=false|text=PMC|href="https://pmc-expert.com"|newTab=true,
    type=success|outline=false|border=false|text=Intro|href="/intro/"|newTab=false,
    type=warning|outline=false|border=false|text=Tables|href="/components/xlsx-tables/"|newTab=false
{% endcapture %}
```

Second, define the cards:

```javascript
{% capture cards %}
    img="partials/media/joy-s.png"|title="Card gallery C1"|file="partials/external-content-demo/card-gallery-c1.md"|||{{ b1 }}~~~
    img="partials/media/man-s.png"|title="Card gallery C2"|file="partials/external-content-demo/card-gallery-c2.md"~~~
    img="partials/media/man-thinking.png"|title="Card gallery C3"|file="partials/external-content-demo/card-gallery-c3.md"|||{{ b3 }}~~~
    img="partials/media/smile-600.png"|title="Card gallery C4"|file="partials/external-content-demo/card-gallery-c4.md"|||{{ b4 }}
{% endcapture %}
```

Note the syntax for defining the cards, especially `~~` at the end of the rows and the `|||` separator. The syntax must be respected in very detail for obtaining a gallery rendered correctly.

Finally render the gallery:

```javascript
{% include elements/card-gallery.html 
  cards=cards
  oneRow=false
%}
```

## Example

 Card gallery C1

This is a card in a card gallery with two links to external references.

 Galleries

 Content

 Card gallery C2

This is a card with in a card gallery, `without button links`. Links can be added inside the card **`text`** as demonstrated here.

 Card gallery C3

This is a card in a card gallery with one link to external references.

 Intro

 Card gallery C4

This is a card in a card gallery with three classic link buttons to external references.

 PMC

 Intro

 Tables

## Parameters

- `cards`: the list of cards from the gallery
- `oneRow`: sets the display mode on desktop, rows of 3 cards or a single row with horizontal scroll. Note that, on mobile, the card galleries are always shown on a single row with horizontal scroll.

# Gallery from folder

The easiest way to create a card gallery is to create it from a folder. The source folder must contain the card definitions, one file per card. The following example is based on the following folder:

```
📁 card-gallery-demo/
├── 📄 c1.md
├── 📄 c2.md
├── 📄 c3.md
└── 📄 c4.md
```

A card definition file looks like is shown below:

```javascript
---
img: partials/media/smile-600.png
cardTitle: Card gallery C4
file: partials/external-content-demo/card-gallery-c4.md
---

type=primary|outline=false|border=false|text=PMC|href="https://pmc-expert.com"|newTab=true,
type=success|outline=false|border=false|text=Intro|href="/intro/"|newTab=false,
type=warning|outline=false|border=false|text=Tables|href="/components/xlsx-tables/"|newTab=false
```

## Example

```javascript
{% include elements/card-gallery-from-folder.html 
  folder="partials/card-gallery-demo/"
  oneRow=true
%}
```

 Card gallery C1

This is a card in a card gallery with two links to external references.

 Galleries

 Content

 Card gallery C2

This is a card with in a card gallery, `without button links`. Links can be added inside the card **`text`** as demonstrated here.

 Card gallery C3

This is a card in a card gallery with one link to external references.

 Intro

 Card gallery C4

This is a card in a card gallery with three classic link buttons to external references.

 PMC

 Intro

 Tables

## Parameters

- `folder`: the folder where the cards definition files are located
- `oneRow`: sets the display mode on desktop, rows of 3 cards or a single row with horizontal scroll. Note that, on mobile, the card galleries are always shown on a single row with horizontal scroll.
