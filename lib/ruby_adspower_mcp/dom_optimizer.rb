# frozen_string_literal: true

require "json"

module RubyAdsPowerMCP
  # Reduces DOM payloads returned to the agent by stripping non-essential
  # markup, attributes, comments and whitespace.
  module DomOptimizer
    REMOVED_TAG_NAMES = %w[
      script style noscript svg canvas template link meta base source track object embed
    ].freeze

    ALLOWED_ATTRIBUTE_NAMES = %w[
      id class name type value href src action method for placeholder alt title role
      aria-label disabled checked selected required readonly tabindex contenteditable
      rel target colspan rowspan width height
    ].freeze

    HELPERS_JS = <<~JS
      const REMOVE_TAGS = new Set(#{REMOVED_TAG_NAMES.map(&:upcase).to_json});
      const ALLOW_ATTRS = new Set(#{ALLOWED_ATTRIBUTE_NAMES.map(&:downcase).to_json});
      const INLINE_TAGS = new Set(['A','ABBR','B','BDI','BDO','CITE','CODE','DATA','DFN','EM','I','KBD','MARK','Q','RP','RT','RUBY','S','SAMP','SMALL','SPAN','STRONG','SUB','SUP','TIME','U','VAR','WBR']);

      function isInlineSibling(sibling) {
        if (!sibling) return false;
        if (sibling.nodeType === Node.TEXT_NODE) return true;
        if (sibling.nodeType !== Node.ELEMENT_NODE) return false;
        return INLINE_TAGS.has(sibling.tagName.toUpperCase());
      }

      function preserveWhitespace(node) {
        return isInlineSibling(node.previousSibling) && isInlineSibling(node.nextSibling);
      }

      function isHidden(el) {
        if (el.hasAttribute('hidden')) return true;
        const ariaHidden = el.getAttribute('aria-hidden');
        if (ariaHidden && ariaHidden.toLowerCase() === 'true') return true;
        const style = el.getAttribute('style');
        if (style && /display\\s*:\\s*none|visibility\\s*:\\s*hidden/i.test(style)) return true;
        return false;
      }

      function cleanAttributes(el) {
        for (const attr of Array.from(el.attributes)) {
          const name = attr.name.toLowerCase();
          if (!ALLOW_ATTRS.has(name)) {
            el.removeAttribute(attr.name);
            continue;
          }
          if ((name === 'href' || name === 'src') && /^(data:|javascript:)/i.test(attr.value)) {
            el.removeAttribute(attr.name);
          }
        }
      }

      function cleanTree(root) {
        const comments = [];
        const commentWalker = document.createTreeWalker(root, NodeFilter.SHOW_COMMENT);
        while (commentWalker.nextNode()) comments.push(commentWalker.currentNode);
        for (const node of comments) {
          if (node.parentNode) node.parentNode.removeChild(node);
        }

        const elements = Array.from(root.querySelectorAll('*'));
        for (const el of elements) {
          if (!el.parentNode) continue;
          const tag = el.tagName.toUpperCase();
          if (REMOVE_TAGS.has(tag) || isHidden(el)) {
            el.remove();
            continue;
          }
          cleanAttributes(el);
        }
        if (root.nodeType === Node.ELEMENT_NODE) cleanAttributes(root);

        const texts = [];
        const textWalker = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        while (textWalker.nextNode()) texts.push(textWalker.currentNode);
        for (const node of texts) {
          if (!node.parentNode) continue;
          const collapsed = node.nodeValue.replace(/\\s+/g, ' ').trim();
          if (collapsed.length > 0) {
            node.nodeValue = collapsed;
          } else if (node.nodeValue.length > 0 && preserveWhitespace(node)) {
            node.nodeValue = ' ';
          } else {
            node.remove();
          }
        }
        return root;
      }
    JS

    DOCUMENT_JS = <<~JS
      #{HELPERS_JS}
      const clone = document.documentElement.cloneNode(true);
      cleanTree(clone);
      return clone.outerHTML;
    JS

    ELEMENT_JS = <<~JS
      #{HELPERS_JS}
      const clone = arguments[0].cloneNode(true);
      cleanTree(clone);
      return clone.outerHTML;
    JS

    module_function

    def optimize_document(driver)
      driver.execute_script(DOCUMENT_JS).to_s
    end

    def optimize_element(driver, element)
      driver.execute_script(ELEMENT_JS, element).to_s
    end

    def optimize_text(text)
      text.to_s.gsub(/\s+/, " ").strip
    end

    def optimize_attributes(attributes)
      return {} unless attributes.is_a?(Hash)

      attributes.each_with_object({}) do |(key, value), output|
        name = key.to_s.downcase
        next unless ALLOWED_ATTRIBUTE_NAMES.include?(name)
        next if %w[href src].include?(name) && value.to_s.match?(/\A(data:|javascript:)/i)

        output[key] = value
      end
    end
  end
end
