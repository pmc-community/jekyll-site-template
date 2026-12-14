# Summary

Going live with the site is a pretty straight forward process which involves tuning of the appearance (if needed), building and testing in the development environment and publishing (deploying) in production environment. We make available the necessary tools for each step of this process, including a set of automatic tests carried out during the build process to identify those errors that, usually, can generate the highest level of frustration when dealing with content heavily based on text (thus, being subject to potential many spelling issues) or content which can contain a high number of internal and external links (which may become broken sometimes) or content imported from external sources (which may become unavailable sometimes).

# Usage

A normal flow for going live would be:

**`Set appearance`** ↔️ **`Build`** ↔️ **`Corrections`** ↔️ **`Test locally`** ➡️ **`Deploy`**

- **`Set appearance`** means to set the branding an colors of the site
- **`Build`** means go generate the site, running the automatic testing and the spell checking
- **`Test locally`** means to serve the site on the development environment and test its functionality
- **`Deploy`** means to update the production environment (such as on-prem, or Github pages or Netlify, or similar)
