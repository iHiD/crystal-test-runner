require "compiler/crystal/syntax"

# Prints a copy of a Crystal file with calls to the line tracer in
# program/features/trace.cr inserted as text.
#
# Every inserted piece ends with a location pragma, such as
# `#<loc:"main.cr",12,5>`, which tells the compiler where the next original
# token really is. So compile errors and stack traces of the traced copy name
# the student's own lines and columns.
#
# `total += i` on line 6 becomes
# `::Worlds.assigned(6, "total", (#<loc:"main.cr",6,5>total += i))#<loc:"main.cr",6,15>`.
#
# Usage: instrument main.cr > traced/main.cr
module WorldsInstrument
  # A piece of text to insert before the character at line and column.
  # At one place, pieces with a lower order come first.
  record Insert, line : Int32, column : Int32, order : Int32, text : String

  CLOSE  = 0
  PARAMS = 1
  LINE   = 2
  OPEN   = 3

  # Statements that run nothing where they stand, or that a call can't precede.
  DECLARATIONS = {
    Crystal::Def, Crystal::ClassDef, Crystal::ModuleDef, Crystal::Require, Crystal::Macro,
    Crystal::Nop, Crystal::TypeDeclaration, Crystal::Alias, Crystal::EnumDef, Crystal::LibDef,
    Crystal::FunDef, Crystal::AnnotationDef, Crystal::Annotation, Crystal::VisibilityModifier,
    Crystal::Include, Crystal::Extend, Crystal::MacroIf, Crystal::MacroFor, Crystal::MacroExpression,
    Crystal::MacroLiteral, Crystal::MacroVerbatim, Crystal::TypeDef, Crystal::CStructOrUnionDef,
  }

  # Words that start a clause of the statement around them.
  CLAUSES = %w(elsif else when in then rescue ensure end do)

  class Instrumenter < Crystal::Visitor
    getter inserts = [] of Insert
    @lines : Array(String)
    @marked = Set({Int32, Int32}).new
    # Above zero inside the condition of an if, while or case. Assignments
    # there are left alone, because wrapping them in a call would stop the
    # compiler from narrowing the variable's type in the branch.
    @in_condition = 0
    # True in the body of a class, struct, module or enum, where an
    # assignment is an argument to a macro such as `property`.
    @in_type = false

    def initialize(@file : String, source : String)
      @lines = source.split('\n')
    end

    def pragma(line : Int32, column : Int32) : String
      %(#<loc:"#{@file}",#{line},#{column}>)
    end

    def text_at(location : Crystal::Location) : String
      @lines[location.line_number - 1]?.try(&.[(location.column_number - 1)..]?) || ""
    end

    def insert(line : Int32, column : Int32, order : Int32, text : String) : Nil
      @inserts << Insert.new(line, column, order, text)
    end

    # Marks each statement of a body with a call that announces its line.
    # A loop, block or if written on one line already announces its line, so
    # its statements on that line (`owner_line`) don't announce it again.
    # `def initialize(@count)` adds `@count = count` to the body at the
    # parameter's place. Statements before `after` are such additions.
    def body(node : Crystal::ASTNode?, params : Array(String) = [] of String, params_line : Int32? = nil, owner_line : Int32? = nil, after : Crystal::Location? = nil) : Nil
      statements = case node
                   when Crystal::Expressions
                     node.keyword.paren? ? [node] of Crystal::ASTNode : node.expressions
                   when Crystal::ExceptionHandler
                     # A method with rescue clauses has an implicit begin.
                     node.implicit ? [] of Crystal::ASTNode : [node] of Crystal::ASTNode
                   when Crystal::ASTNode then [node] of Crystal::ASTNode
                   else                       [] of Crystal::ASTNode
                   end
      if node.is_a?(Crystal::ExceptionHandler) && node.implicit
        body(node.body, params, params_line, owner_line, after)
        return
      end
      if after
        statements = statements.reject do |statement|
          (loc = statement.location) && {loc.line_number, loc.column_number} <= {after.line_number, after.column_number}
        end
      end

      if params_line && (first = statements.find { |s| statement_location(s) })
        loc = statement_location(first).not_nil!
        params.each do |name|
          insert(loc.line_number, loc.column_number, PARAMS,
            %(::Worlds.assigned(#{params_line}, #{name.inspect}, #{name});#{pragma(loc.line_number, loc.column_number)}))
        end
      end

      statements.each { |statement| mark(statement, owner_line) }
    end

    def statement_location(node : Crystal::ASTNode) : Crystal::Location?
      return nil if DECLARATIONS.any? { |kind| node.class == kind }
      loc = node.location || return nil
      word = text_at(loc)[/\A\w+/]?
      return nil if word && CLAUSES.includes?(word)
      loc
    end

    def mark(node : Crystal::ASTNode, owner_line : Int32? = nil) : Nil
      loc = statement_location(node) || return
      line, column = loc.line_number, loc.column_number
      if line != owner_line && @marked.add?({line, column})
        insert(line, column, LINE, "::Worlds.line(#{line});#{pragma(line, column)}")
      end
      watch_receiver(node)
    end

    # A statement such as `items << 3` or `counts["a"] = 1` changes a local
    # variable through a method. The tracer reports the variable afterwards
    # if its value changed.
    def watch_receiver(node : Crystal::ASTNode) : Nil
      return unless node.is_a?(Crystal::Call)
      receiver = node.obj
      return unless receiver.is_a?(Crystal::Var)
      return if receiver.name == "self" || receiver.name.starts_with?("__")
      start = receiver.location || return
      finish = end_of(node) || return
      return unless text_at(start).starts_with?(receiver.name)
      name = receiver.name
      insert(start.line_number, start.column_number, OPEN,
        %[::Worlds.touched(#{start.line_number}, #{name.inspect}, ::Worlds.snapshot(#{name}), (#{pragma(start.line_number, start.column_number)}])
      insert(finish.line_number, finish.column_number + 1, CLOSE,
        %[), #{name})#{pragma(finish.line_number, finish.column_number + 1)}])
    end

    # Where a closing piece can go after a node. A heredoc's text starts on
    # the next line, so the piece goes right after its `<<-NAME`. Any other
    # node with a heredoc inside it is left alone.
    def end_of(node : Crystal::ASTNode) : Crystal::Location?
      start = node.location || return nil
      if heredoc = text_at(start)[/\A<<[-~]('?)\w+\1/]?
        return Crystal::Location.new(start.filename, start.line_number, start.column_number + heredoc.size - 1)
      end
      finish = node.end_location || return nil
      (start.line_number..finish.line_number).each do |number|
        return nil if @lines[number - 1]?.try { |text| text.includes?("<<-") || text.includes?("<<~") }
      end
      finish
    end

    def visit(node : Crystal::Expressions)
      true
    end

    def visit(node : Crystal::ClassDef | Crystal::ModuleDef | Crystal::EnumDef | Crystal::LibDef)
      saved = @in_type
      @in_type = true
      node.accept_children(self)
      @in_type = saved
      false
    end

    def visit(node : Crystal::Def)
      return false if node.abstract?
      params = node.args.map(&.name).reject { |name| name.empty? || name.starts_with?("_") }
      body(node.body, params, node.location.try(&.line_number), after: node.args.last?.try(&.location))
      within_body { node.body.accept(self) }
      false
    end

    def visit(node : Crystal::Block)
      params = node.args.map(&.name).reject { |name| name.empty? || name.starts_with?("_") }
      body(node.body, params, node.location.try(&.line_number), node.location.try(&.line_number))
      within_body { node.body.accept(self) }
      false
    end

    def visit(node : Crystal::While | Crystal::Until)
      condition { node.cond.accept(self) }
      body(node.body, owner_line: node.location.try(&.line_number))
      node.body.accept(self)
      false
    end

    def visit(node : Crystal::If | Crystal::Unless)
      condition { node.cond.accept(self) }
      # `x if y` and `a ? b : c` are one statement on one line.
      suffix = (node.is_a?(Crystal::If) && node.ternary?) ||
               ((loc = node.location) && (then_loc = node.then.location) &&
                 {then_loc.line_number, then_loc.column_number} <= {loc.line_number, loc.column_number})
      unless suffix
        body(node.then, owner_line: node.location.try(&.line_number))
        body(node.else, owner_line: node.location.try(&.line_number))
      end
      node.then.accept(self)
      node.else.accept(self)
      false
    end

    def visit(node : Crystal::Case)
      condition { node.cond.try(&.accept(self)) }
      node.whens.each do |clause|
        condition { clause.conds.each(&.accept(self)) }
        body(clause.body)
        clause.body.accept(self)
      end
      body(node.else)
      node.else.try(&.accept(self))
      false
    end

    def visit(node : Crystal::ExceptionHandler)
      unless node.suffix
        body(node.body)
        node.rescues.try &.each { |clause| body(clause.body) }
        body(node.else)
        body(node.ensure)
      end
      true
    end

    def visit(node : Crystal::Assign)
      wrap_assignment(node, node.target, node.value) unless node.value.is_a?(Crystal::UninitializedVar)
      true
    end

    def visit(node : Crystal::OpAssign)
      wrap_assignment(node, node.target, node.value)
      true
    end

    def visit(node : Crystal::MultiAssign)
      return true if @in_condition > 0 || @in_type
      names = node.targets.compact_map do |target|
        target = target.exp if target.is_a?(Crystal::Splat)
        target.as?(Crystal::Var).try(&.name)
      end
      names.reject! { |name| name.starts_with?("_") }
      start = node.location
      finish = end_of(node)
      return true if names.empty? || start.nil? || finish.nil?
      return true unless text_at(start).starts_with?(names.first? || "")
      line = start.line_number
      insert(line, start.column_number, OPEN, %[::Worlds.assigned_all(#{line}, {#{names.map(&.inspect).join(", ")}}, begin;#{pragma(line, start.column_number)}])
      insert(finish.line_number, finish.column_number + 1, CLOSE,
        %[;end, {#{names.join(", ")}})#{pragma(finish.line_number, finish.column_number + 1)}])
      true
    end

    def visit(node : Crystal::ASTNode)
      true
    end

    def wrap_assignment(node : Crystal::ASTNode, target : Crystal::ASTNode, value : Crystal::ASTNode) : Nil
      return if @in_condition > 0 || @in_type
      return unless target.is_a?(Crystal::Var)
      return if target.name.starts_with?("_")
      start = node.location || return
      finish = end_of(value) || return
      return unless text_at(start).starts_with?(target.name)
      line = start.line_number
      insert(line, start.column_number, OPEN,
        %[::Worlds.assigned(#{line}, #{target.name.inspect}, (#{pragma(line, start.column_number)}])
      insert(finish.line_number, finish.column_number + 1, CLOSE,
        %[))#{pragma(finish.line_number, finish.column_number + 1)}])
    end

    def condition(&)
      @in_condition += 1
      yield
    ensure
      @in_condition -= 1
    end

    # A block or method inside a condition or a class body has statements of its own.
    def within_body(&)
      saved_condition, saved_type = @in_condition, @in_type
      @in_condition, @in_type = 0, false
      yield
    ensure
      @in_condition, @in_type = saved_condition.not_nil!, saved_type.not_nil!
    end
  end

  def self.instrument(file : String, source : String) : String
    parser = Crystal::Parser.new(source)
    parser.filename = file
    program = parser.parse

    instrumenter = Instrumenter.new(file, source)
    instrumenter.body(program)
    program.accept(instrumenter)

    lines = source.split('\n')
    instrumenter.inserts.group_by(&.line).each do |number, inserts|
      text = lines[number - 1]
      # Insert from the right, so the columns to the left stay where they were.
      inserts.each_with_index.to_a.sort_by { |(i, index)| {i.column, i.order, index} }.reverse_each do |(i, _)|
        column = i.column - 1
        next if column > text.size
        text = text[0, column] + i.text + text[column..]
      end
      lines[number - 1] = text
    end
    lines.join('\n')
  end
end

file = ARGV[0]? || abort("usage: instrument main.cr")
print WorldsInstrument.instrument(File.basename(file), File.read(file))
