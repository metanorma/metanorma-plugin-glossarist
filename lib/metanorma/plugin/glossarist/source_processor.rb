# frozen_string_literal: true

module Metanorma
  module Plugin
    module Glossarist
      # Line-oriented source preprocessing shared by both front ends.
      #
      # The Asciidoctor front end drives it through DatasetPreprocessor
      # (which supplies the Asciidoctor document and reader lines); the
      # model front end drives it through the Ceradoc before_parse hook
      # (which supplies a Model::Document and the source text). Nothing in
      # this class depends on Asciidoctor: it reads only the document
      # attributes and path resolver that both document contexts expose.
      class SourceProcessor
        DATASET_ATTR_REGEX = /^:glossarist-dataset:\s*(.*?)$/m
        IMPORT_REGEX = /^glossarist::import\[(.*?)\]$/m
        IMPORT_SECTIONS_REGEX = /^glossarist::import_sections\[(.*?)\]$/m
        RENDER_REGEX = /^glossarist::render\[(.*?)\]$/m
        BLOCK_REGEX = /^\[glossarist,(.+?),(.+?)\]$/m
        BIBLIOGRAPHY_REGEX = /^glossarist::render_bibliography\[(.*?)\]$/m
        BIBLIOGRAPHY_ENTRY_REGEX =
          /^glossarist::render_bibliography_entry\[(.*?)\]$/m
        NON_VERBAL_REGEX =
          /^glossarist::render_(figures|tables|formulas)\[(.*?)\]$/m

        BIB_ANCHOR_REGEX = /^\*\s*\[\[\[([^,]+)/

        RENDER_OPTIONS = %w[anchor-prefix].freeze

        attr_reader :file_system

        def initialize(document)
          @document = document
          @file_system = relative_file_path(document, "")
          @registry = DatasetRegistry.new
          @renderer = TemplateRenderer.new(
            file_system: @file_system,
            document_citations: @registry.document_citations,
          )
          @rendered_concepts = []
          @title_depth = 2
          @existing_bib_anchors = []
          @seen_glossarist = false
        end

        # Expands the directives in +text+ (one document or include file),
        # returning the processed source text. Processor state persists
        # across calls so a source parse's includes share the registered
        # datasets, rendered concepts, heading depth and bibliography
        # anchors of the document.
        def process(text)
          output = prepare_document(text.lines(chomp: true).to_enum).to_s
          return output unless text.end_with?("\n") && !output.empty? &&
            !output.end_with?("\n")

          "#{output}\n"
        end

        # Expands the directives in an enumerator/array of lines, returning
        # the processed text. Used by the Asciidoctor preprocessor, whose
        # reader already splits the source into lines.
        def process_lines(lines)
          prepare_document(lines.to_enum).to_s
        end

        def seen_glossarist?
          @seen_glossarist
        end

        private

        def prepare_document(input_lines, end_mark = nil, skip_dataset: false)
          liquid_doc = Document.new
          liquid_doc.file_system = @file_system
          liquid_doc.registry = @registry

          loop do
            current_line = input_lines.next
            break if end_mark && current_line == end_mark

            unless skip_dataset && current_line.start_with?(":glossarist-dataset:")
              process_line(input_lines, current_line, liquid_doc)
            end
          end

          liquid_doc
        end

        def process_line(input_lines, current_line, liquid_doc)
          handler = directive_handler(current_line)
          if handler
            handler.call(input_lines, liquid_doc)
          else
            handle_plain_line(current_line, liquid_doc)
          end
        end

        # Returns a callable that handles the directive on +line+, or nil
        # for plain content. Keeping the dispatch table small (regex →
        # block) lets us add a new directive by appending one entry.
        def directive_handler(line)
          if (m = line.match(DATASET_ATTR_REGEX))
            ->(lines, ldoc) { process_dataset_tag(lines, ldoc, m) }
          elsif (m = line.match(RENDER_REGEX))
            ->(_, ldoc) { process_render_tag(ldoc, m) }
          elsif (m = line.match(IMPORT_SECTIONS_REGEX))
            ->(_, ldoc) { process_import_sections_tag(ldoc, m) }
          elsif (m = line.match(IMPORT_REGEX))
            ->(_, ldoc) { process_import_tag(ldoc, m) }
          elsif (m = line.match(BIBLIOGRAPHY_REGEX))
            ->(_, ldoc) { process_bibliography(ldoc, m) }
          elsif (m = line.match(BIBLIOGRAPHY_ENTRY_REGEX))
            ->(_, ldoc) { process_bibliography_entry(ldoc, m) }
          elsif (m = line.match(NON_VERBAL_REGEX))
            ->(_, ldoc) { process_non_verbal(ldoc, m) }
          elsif (m = line.match(BLOCK_REGEX))
            ->(lines, ldoc) { process_glossarist_block(ldoc, lines, m) }
          end
        end

        def handle_plain_line(current_line, liquid_doc)
          if /^==+ \S/.match?(current_line)
            @title_depth = current_line.sub(/ .*$/, "").size
          end
          if (match = current_line.match(BIB_ANCHOR_REGEX))
            @existing_bib_anchors << match[1]
          end
          liquid_doc.add_raw(current_line)
        end

        def process_dataset_tag(input_lines, liquid_doc, match)
          @seen_glossarist = true
          @registry.register(@document, match[1])
          liquid_doc.add_raw(prepare_document(input_lines).to_s)
        end

        def process_glossarist_block(liquid_doc, input_lines, match)
          @seen_glossarist = true
          end_mark = input_lines.next

          params, template = prepare_glossarist_block_params(match)
          section = <<~SECTION.strip
            {% with_glossarist_context #{params} %}
            #{prepare_document(input_lines, end_mark, skip_dataset: true)}
            {% endwith_glossarist_context %}
          SECTION

          if template
            liquid_doc.add_rendered(section, template: template)
          else
            liquid_doc.add_rendered(section)
          end
        end

        def prepare_glossarist_block_params(match)
          path = get_context_path(match[1])
          matched_arr = match[2].split(",").map(&:strip)
          context_name = matched_arr.last

          params = ["#{context_name}=#{path}"]
          template = nil

          matched_arr[0..-2].each do |item|
            if item.start_with?("filter=")
              filters = item.delete_prefix("filter=").strip
              params << filters
            elsif item.start_with?("template=")
              template = relative_file_path(@document,
                                            item.delete_prefix("template=").strip)
            end
          end

          [params.join(";"), template]
        end

        def get_context_path(key)
          @registry.context_path(key) || relative_file_path(@document, key)
        end

        def process_render_tag(liquid_doc, match)
          @seen_glossarist = true
          matches = match[1].split(",").map(&:strip)
          context_name = matches[0]
          concept_name = matches[1]
          options = parse_options(matches[2..])

          concept = @registry.find_concept(context_name, concept_name)
          return unless concept

          @rendered_concepts << concept
          renderer = @renderer
          rendered = renderer.render_concept(concept,
                                             depth: @title_depth,
                                             anchor_prefix: options["anchor-prefix"],
                                             non_verbal: non_verbal_for(context_name))
          liquid_doc.add_raw("\n#{rendered}")
        end

        def process_import_tag(liquid_doc, match)
          @seen_glossarist = true
          matches = match[1].split(",").map(&:strip)
          context_name = matches[0]
          options = parse_options(matches[1..])
          dataset = @registry.resolve_dataset(nil, context_name)
          return unless dataset

          filter_options = options.except(*RENDER_OPTIONS)
          concepts = ConceptFilter.new(filter_options)
            .apply(dataset, register: @registry.register_for(context_name))
          concepts = concepts.select(&:default_designation)
          @rendered_concepts.concat(concepts)
          renderer = @renderer
          rendered = renderer.render_concepts(concepts,
                                              depth: @title_depth,
                                              anchor_prefix: options["anchor-prefix"],
                                              non_verbal: non_verbal_for(context_name))
          liquid_doc.add_raw("\n#{rendered}")
        end

        def process_import_sections_tag(liquid_doc, match)
          @seen_glossarist = true
          matches = match[1].split(",").map(&:strip)
          context_name = matches[0]
          options = parse_options(matches[1..])

          dataset = @registry.resolve_dataset(nil, context_name)
          return unless dataset

          register = @registry.register_for(context_name)
          sections = register&.sections
          if sections.nil? || sections.empty?
            # A dataset without a register.yaml renders from auto-derived
            # sections (one per declared section domain), instead of
            # silently emitting nothing.
            register = auto_register(dataset)
            sections = register&.sections
          end
          return unless sections && !sections.empty?

          parts = render_sections(dataset, register, sections, context_name, options)
          liquid_doc.add_raw("\n#{parts.join("\n\n")}")
        end

        # Sections derived from the concepts' declared section domains
        # (`concept_id: section-<id>`), for datasets shipped without a
        # register.yaml.
        def auto_register(dataset)
          ids = dataset.filter_map do |concept|
            Array(concept&.data&.domains)
              .select { |domain| domain.ref_type == SectionMembership::SECTION_REF_TYPE }
              .filter_map { |domain| domain.concept_id&.delete_prefix(SectionMembership::SECTION_ID_PREFIX) }
              .first
          end.uniq.sort

          return nil if ids.empty?

          ::Glossarist::DatasetRegister.new(
            sections: ids.map do |id|
              ::Glossarist::Section.new(id: id, names: { "eng" => id })
            end,
          )
        end

        def render_sections(dataset, register, sections, context_name, options)
          filtered = section_filter(options).apply(
            sections,
            populated: populated_section_ids(dataset, register),
          )
          renderer = SectionRenderer.new(
            dataset: dataset,
            register: register,
            renderer: @renderer,
            depth: @title_depth,
            sort_by: options["sort_by"] || SectionRenderer::DEFAULT_SORT_BY,
            anchor_prefix: options["anchor-prefix"],
            non_verbal: non_verbal_for(context_name),
          )
          renderer.render(filtered) do |concepts|
            @rendered_concepts.concat(concepts)
          end
        end

        def section_filter(options)
          SectionFilter.new(
            exclude: (options["section_exclude"] || "").split("|"),
            include: (options["section_include"] || "").split("|"),
          )
        end

        # IDs of the register sections that own concepts directly. A
        # hierarchical register groups schemas under structural category
        # sections; the section filter descends through structural nodes
        # and stops at the sections named here.
        def populated_section_ids(dataset, register)
          membership = SectionMembership.new(register)
          dataset.each_with_object({}) do |concept, ids|
            membership.direct_section_ids(concept).each { |id| ids[id] = true }
          end
        end

        # Builds a NonVerbalRenderer scoped to a dataset context, or
        # returns nil if the dataset has no figures/tables/formulas. The
        # resulting renderer is passed through to TemplateRenderer and
        # SectionRenderer so concept-attached refs render as AsciiDoc
        # blocks alongside the concept body.
        def non_verbal_for(context_name)
          collections = @registry.non_verbal_collections(context_name)
          return nil if collections.empty?

          NonVerbalRenderer.new(collections: collections)
        end

        def process_bibliography(liquid_doc, match)
          @seen_glossarist = true
          dataset_name = match[1].strip
          concepts = if @rendered_concepts.empty?
                       @registry.resolve_dataset(
                         @document, dataset_name
                       )
                     else
                       @rendered_concepts
                     end
          return unless concepts && !concepts.empty?

          renderer = BibliographyRenderer.new(
            existing_anchors: @existing_bib_anchors,
            bibliography: @registry.bibliography_for(dataset_name),
            documents: @registry.document_citations,
          )
          liquid_doc.add_raw(renderer.render_all(concepts))
        end

        def process_bibliography_entry(liquid_doc, match)
          @seen_glossarist = true
          dataset_name, concept_name = match[1].split(",").map(&:strip)
          concept = @registry.find_concept(dataset_name, concept_name, @document)
          return unless concept

          renderer = BibliographyRenderer.new(
            existing_anchors: @existing_bib_anchors,
            bibliography: @registry.bibliography_for(dataset_name),
            documents: @registry.document_citations,
          )
          entry = renderer.render_entry(concept)
          liquid_doc.add_raw(entry) if entry
        end

        # Renders all dataset-level entities of a non-verbal kind
        # (figures, tables, formulas) as AsciiDoc blocks. The directive
        # shape is +glossarist::render_<kind>[dataset]+.
        def process_non_verbal(liquid_doc, match)
          @seen_glossarist = true
          kind = :"#{match[1]}"
          dataset_name = match[2].strip
          collection = @registry.non_verbal_collection(dataset_name, kind)
          return if collection.nil? || collection.empty?

          renderer = NonVerbalRenderer.new(collections: { kind => collection })
          rendered = renderer.render_kind(kind)
          liquid_doc.add_raw("\n#{rendered}") unless rendered.empty?
        end

        def relative_file_path(document, file_path)
          return file_path if File.absolute_path?(file_path)

          docfile_directory = File.dirname(
            document.attributes["docfile"] || ".",
          )
          document.path_resolver.system_path(file_path, docfile_directory)
        end

        def parse_options(options_arr)
          return {} if !options_arr || options_arr.empty?

          options_arr.each_with_object({}) do |option, hash|
            key, value = option.split("=", 2)
            hash[key] = value if key && value
          end
        end
      end
    end
  end
end
