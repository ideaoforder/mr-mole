#!/usr/bin/env ruby
# frozen_string_literal: true

# Builds the starter art for Mr. Mole: Minecraft Bedrock-style ".geo.json"
# models plus painted PNG textures. No gems needed.
#
#   ruby tools/build_art.rb              # rebuild everything
#   ruby tools/build_art.rb mole hat     # only models whose id matches
#
# Every model this writes can be opened in Blockbench ("Bedrock Entity"). Once
# you've hand-edited one there, delete its definition below (or just don't
# rebuild it) so your edits don't get overwritten.
#
# Coordinates are Bedrock model units (16 = 1 meter, 1 block). Models face -Z
# (north). +X in Bedrock is the model's LEFT side, same as Minecraft.
#
# Each cube gets a block of texture laid out Minecraft "box UV" style. Paint
# details with `decals:`: one string per pixel row, as you look at that face
# from outside. Characters are looked up in the palette; "." leaves the base
# colour and "_" makes the pixel transparent.

require "json"
require "zlib"
require "fileutils"

ROOT = File.expand_path("..", __dir__)

module PNG
  def self.write(path, width, height, pixels)
    raw = String.new(encoding: Encoding::BINARY)
    height.times do |y|
      raw << "\x00".b
      width.times { |x| raw << pixels[(y * width) + x].pack("C4") }
    end
    png = "\x89PNG\r\n\x1a\n".b
    png << chunk("IHDR", [width, height, 8, 6, 0, 0, 0].pack("NNCCCCC"))
    png << chunk("IDAT", Zlib::Deflate.deflate(raw, Zlib::BEST_COMPRESSION))
    png << chunk("IEND", "".b)
    File.binwrite(path, png)
  end

  def self.chunk(type, data)
    body = type.b + data.b
    [data.bytesize].pack("N") + body + [Zlib.crc32(body)].pack("N")
  end
end

class Model
  BASE_PALETTE = {
    "k" => "#161212", "w" => "#ffffff", "r" => "#d83a3a", "b" => "#3a6fd8",
    "y" => "#f5c542", "g" => "#4caf50", "p" => "#f2a7b0", "o" => "#f0a030",
  }.freeze
  FACE_LIGHT = { "up" => 1.12, "down" => 0.72, "north" => 1.0, "south" => 0.94,
                 "east" => 0.88, "west" => 0.88 }.freeze

  Bone = Struct.new(:name, :pivot, :parent, :rotation, :cubes)
  Cube = Struct.new(:origin, :size, :color, :faces, :decals, :rotation, :pivot, :uv)

  attr_reader :id

  def initialize(id, path, palette = {})
    @id = id
    @path = path
    @palette = BASE_PALETTE.merge(palette)
    @bones = []
  end

  def bone(name, pivot, parent: nil, rotation: nil)
    @current = Bone.new(name, pivot, parent, rotation, [])
    @bones << @current
    yield if block_given?
  end

  # color: base colour. faces: per-face base colour overrides.
  def cube(origin, size, color, faces: {}, decals: {}, rotation: nil, pivot: nil)
    raise "#{@id}: cube sizes must be whole numbers" unless size.all? { |s| s.is_a?(Integer) && s.positive? }

    @current.cubes << Cube.new(origin, size, color, faces, decals, rotation, pivot, nil)
  end

  def build!
    tex_w, tex_h = pack_uvs
    FileUtils.mkdir_p(File.join(ROOT, @path))
    PNG.write(File.join(ROOT, @path, "texture.png"), tex_w, tex_h, paint(tex_w, tex_h))
    File.write(File.join(ROOT, @path, "model.geo.json"), JSON.pretty_generate(geometry(tex_w, tex_h)) + "\n")
    puts format("  %-28s %dx%d texture, %d bones", @path, tex_w, tex_h, @bones.size)
  end

  private

  def cubes
    @bones.flat_map(&:cubes)
  end

  # Shelf-pack each cube's box-UV block into the smallest square texture.
  def pack_uvs
    blocks = cubes.map { |c| w, h, d = c.size; [c, (2 * d) + (2 * w), d + h] }
    blocks.sort_by! { |_, bw, bh| [-bh, -bw] }
    [16, 32, 64, 128, 256].each do |size|
      next if blocks.any? { |_, bw, _| bw > size }

      x = y = row = 0
      placed = blocks.map do |c, bw, bh|
        if x + bw > size
          x = 0
          y += row
          row = 0
        end
        spot = [c, x, y]
        x += bw
        row = [row, bh].max
        spot
      end
      next if y + row > size

      placed.each { |c, px, py| c.uv = [px, py] }
      return [size, size]
    end
    raise "#{@id}: too much texture to fit in 256x256"
  end

  def face_rects(cube)
    u, v = cube.uv
    w, h, d = cube.size
    {
      "east" => [u, v + d, d, h], "north" => [u + d, v + d, w, h],
      "west" => [u + d + w, v + d, d, h], "south" => [u + (2 * d) + w, v + d, w, h],
      "up" => [u + d, v, w, d], "down" => [u + d + w, v, w, d],
    }
  end

  def paint(tex_w, tex_h)
    pixels = Array.new(tex_w * tex_h) { [0, 0, 0, 0] }
    rng = Random.new(@id.sum)
    cubes.each do |cube|
      face_rects(cube).each do |face, (fx, fy, fw, fh)|
        light = FACE_LIGHT.fetch(face)
        base = rgba(cube.faces.fetch(face.to_sym, cube.color))
        fh.times do |y|
          fw.times do |x|
            pixels[((fy + y) * tex_w) + fx + x] = shade(base, light * (1 + ((rng.rand - 0.5) * 0.1)))
          end
        end
        Array(cube.decals[face.to_sym]).each_with_index do |row, y|
          row.each_char.with_index do |ch, x|
            next if ch == "." || x >= fw || y >= fh

            color = ch == "_" ? [0, 0, 0, 0] : shade(rgba(@palette.fetch(ch)), light)
            pixels[((fy + y) * tex_w) + fx + x] = color
          end
        end
      end
    end
    pixels
  end

  def geometry(tex_w, tex_h)
    {
      "format_version" => "1.12.0",
      "minecraft:geometry" => [{
        "description" => {
          "identifier" => "geometry.#{@id}", "texture_width" => tex_w, "texture_height" => tex_h,
          "visible_bounds_width" => 3, "visible_bounds_height" => 3, "visible_bounds_offset" => [0, 1, 0],
        },
        "bones" => @bones.map do |b|
          bone = { "name" => b.name, "pivot" => b.pivot }
          bone["parent"] = b.parent if b.parent
          bone["rotation"] = b.rotation if b.rotation
          bone["cubes"] = b.cubes.map do |c|
            cube = { "origin" => c.origin, "size" => c.size, "uv" => c.uv }
            cube["rotation"] = c.rotation if c.rotation
            cube["pivot"] = c.pivot if c.pivot
            cube
          end
          bone.delete("cubes") if bone["cubes"].empty?
          bone
        end,
      }],
    }
  end

  def rgba(hex)
    h = hex.delete("#")
    [h[0, 2], h[2, 2], h[4, 2], h.length >= 8 ? h[6, 2] : "ff"].map { |x| x.to_i(16) }
  end

  def shade(color, factor)
    color[0, 3].map { |c| (c * factor).round.clamp(0, 255) } + [color[3]]
  end
end

MODELS = []
def model(id, path, palette = {}, &block)
  m = Model.new(id, path, palette)
  m.instance_eval(&block)
  MODELS << m
end

# --- Mr. Mole ---------------------------------------------------------------

model "mr_mole", "characters/mr_mole", "n" => "#3a2626" do
  fur = "#5b4a42"
  pink = "#f2a7b0"
  bone "body", [0, 6, 0] do
    cube [-5, 2, -6], [10, 8, 12], fur, faces: { down: "#7a675c" }
  end
  bone "head", [0, 7, -6], parent: "body" do
    cube [-4, 3, -11], [8, 7, 5], fur, decals: { north: ["........", "........", ".k....k.", "........"] }
  end
  bone "snout", [0, 5, -11], parent: "head" do
    cube [-2, 4, -14], [4, 3, 3], pink, decals: { north: ["....", ".nn.", "...."] }
  end
  bone "leftArm", [5, 4, -4], parent: "body" do
    cube [5, 1, -8], [3, 2, 4], pink, decals: { north: ["w.w"] }
  end
  bone "rightArm", [-5, 4, -4], parent: "body" do
    cube [-8, 1, -8], [3, 2, 4], pink, decals: { north: ["w.w"] }
  end
  bone "leftLeg", [3, 2, 3], parent: "body" do
    cube [2, 0, 1], [3, 2, 4], pink
  end
  bone "rightLeg", [-3, 2, 3], parent: "body" do
    cube [-5, 0, 1], [3, 2, 4], pink
  end
  bone "tail", [0, 5, 6], parent: "body" do
    cube [-1, 4, 6], [2, 1, 3], pink
  end
end

# --- Villagers ----------------------------------------------------------------

model "granny_hedge", "creatures/granny_hedge", "c" => "#e88a9a", "n" => "#2a1a1a", "s" => "#e6d4b4" do
  spines = "#6b4a2f"
  face = "#e8c9a0"
  bone "body", [0, 5, 0] do
    cube [-5, 1, -5], [10, 8, 10], spines,
         decals: { up: ["s...s...s.", "...s...s..", ".s...s...s", "...s...s..", "s...s...s.",
                        "...s...s..", ".s...s...s", "...s...s..", "s...s...s.", "...s...s.."] }
  end
  bone "spikes", [0, 9, 0], parent: "body" do
    [[-4, -3], [-1, -4], [2, -3], [-3, 1], [1, 0], [-1, 3], [2, 3]].each do |x, z|
      cube [x, 9, z], [2, 2, 2], spines, faces: { up: "#d8c3a0" }
    end
  end
  bone "shawl", [0, 4, -5], parent: "body" do
    cube [-5, 2, -6], [10, 4, 2], "#8e5aa8", decals: { north: ["..........", "....yy....", "....yy...."] }
  end
  bone "head", [0, 5, -6], parent: "body" do
    cube [-3, 3, -10], [6, 5, 4], face,
         decals: { north: ["......", ".k..k.", "......", "c....c", "......"] }
  end
  bone "nose", [0, 4, -10], parent: "head" do
    cube [-1, 4, -12], [2, 2, 2], face, decals: { north: ["nn", ".."] }
  end
  bone "leftArm", [3, 1, -3], parent: "body" do
    cube [2, 0, -4], [2, 1, 2], face
  end
  bone "rightArm", [-3, 1, -3], parent: "body" do
    cube [-4, 0, -4], [2, 1, 2], face
  end
  bone "leftLeg", [3, 1, 2], parent: "body" do
    cube [2, 0, 1], [2, 1, 2], face
  end
  bone "rightLeg", [-3, 1, 2], parent: "body" do
    cube [-4, 0, 1], [2, 1, 2], face
  end
end

model "ollie_owl", "creatures/ollie_owl", "e" => "#e6d3b0", "c" => "#2c4a8f" do
  feathers = "#8a6a4a"
  bone "body", [0, 6, 0] do
    cube [-4, 2, -3], [8, 9, 7], feathers,
         decals: { north: ["........", ".eeeeee.", ".eeeeee.", ".eeeeee.", ".eeeeee.",
                           ".eeeeee.", "..eeee..", "..eeee..", "........"] }
  end
  bone "head", [0, 11, 0], parent: "body" do
    cube [-4, 11, -3], [8, 6, 7], feathers,
         decals: { north: ["........", ".ww..ww.", ".wk..kw.", "...oo...", "...oo...", "........"] }
  end
  bone "cap", [0, 17, 0], parent: "head" do
    cube [-4, 17, -3], [8, 2, 7], "#3b5bab", decals: { north: ["...yy...", "........"] }
    cube [-4, 17, -5], [8, 1, 2], "#2c4a8f"
  end
  bone "satchel", [0, 6, 4], parent: "body" do
    cube [-3, 4, 4], [6, 4, 1], "#a0522d", decals: { south: ["......", "..yy..", "......", "......"] }
  end
  bone "leftWing", [4, 10, 0], parent: "body" do
    cube [4, 3, -2], [1, 7, 5], "#6e5238"
  end
  bone "rightWing", [-4, 10, 0], parent: "body" do
    cube [-5, 3, -2], [1, 7, 5], "#6e5238"
  end
  bone "leftLeg", [2, 2, 0], parent: "body" do
    cube [1, 0, -3], [2, 2, 2], "#f0a830"
  end
  bone "rightLeg", [-2, 2, 0], parent: "body" do
    cube [-3, 0, -3], [2, 2, 2], "#f0a830"
  end
end

model "freddie_frog", "creatures/freddie_frog", "m" => "#2f5a24", "e" => "#cfe6a0" do
  green = "#5fae4a"
  bone "body", [0, 3, 0] do
    cube [-4, 1, -4], [8, 5, 8], green,
         faces: { down: "#cfe6a0" },
         decals: { north: ["........", "........", "mmmmmmmm", ".eeeeee.", "..eeee.."] }
  end
  bone "eyes", [0, 6, -2], parent: "body" do
    cube [-4, 6, -3], [3, 2, 3], green, decals: { north: ["wkw", "www"] }
    cube [1, 6, -3], [3, 2, 3], green, decals: { north: ["wkw", "www"] }
  end
  bone "crown", [0, 8, -2], parent: "eyes" do
    cube [-1, 6, -1], [2, 1, 2], "#f5c542"
  end
  bone "leftLeg", [3, 2, 2], parent: "body" do
    cube [3, 0, 0], [3, 2, 5], green
  end
  bone "rightLeg", [-3, 2, 2], parent: "body" do
    cube [-6, 0, 0], [3, 2, 5], green
  end
  bone "leftArm", [3, 1, -3], parent: "body" do
    cube [2, 0, -6], [2, 1, 2], green
  end
  bone "rightArm", [-3, 1, -3], parent: "body" do
    cube [-4, 0, -6], [2, 1, 2], green
  end
end

model "hatty_rabbit", "creatures/hatty_rabbit", "n" => "#e88aa0", "i" => "#f2b8c6", "a" => "#ffffff" do
  fur = "#ebe3da"
  bone "body", [0, 5, 0] do
    cube [-4, 2, -3], [8, 8, 6], fur
  end
  bone "apron", [0, 5, -3], parent: "body" do
    cube [-3, 2, -4], [6, 6, 1], "#4a8fd6", decals: { north: ["......", "......", ".aaaa.", ".a..a.", ".aaaa.", "......"] }
  end
  bone "head", [0, 10, 0], parent: "body" do
    cube [-3, 10, -3], [6, 5, 5], fur, decals: { north: ["......", ".k..k.", "..nn..", "......", "......"] }
  end
  bone "ears", [0, 15, 0], parent: "head" do
    cube [-3, 15, -1], [2, 6, 1], fur, decals: { north: ["..", "ii", "ii", "ii", "ii", ".."] }
    cube [1, 15, -1], [2, 6, 1], fur, decals: { north: ["..", "ii", "ii", "ii", "ii", ".."] }
  end
  bone "leftArm", [4, 9, 0], parent: "body" do
    cube [4, 4, -2], [2, 5, 2], fur
  end
  bone "rightArm", [-4, 9, 0], parent: "body" do
    cube [-6, 4, -2], [2, 5, 2], fur
  end
  bone "leftLeg", [2, 2, 0], parent: "body" do
    cube [1, 0, -4], [3, 2, 5], fur
  end
  bone "rightLeg", [-2, 2, 0], parent: "body" do
    cube [-4, 0, -4], [3, 2, 5], fur
  end
  bone "tail", [0, 5, 3], parent: "body" do
    cube [-1, 4, 3], [2, 2, 2], "#ffffff"
  end
end

# An example of a creature your kid might make (it lives in creatures/ too).
model "sparkle_snail", "creatures/sparkle_snail", "q" => "#e6a0f0", "s" => "#fff7a0" do
  body = "#e8d35a"
  bone "body", [0, 1, 0] do
    cube [-2, 0, -6], [4, 2, 10], body
    cube [-2, 2, -6], [4, 3, 2], body, decals: { north: ["....", "....", ".kk."] }
  end
  bone "eyes", [0, 5, -5], parent: "body" do
    cube [-2, 5, -6], [1, 3, 1], body, faces: { up: "#161212" }
    cube [1, 5, -6], [1, 3, 1], body, faces: { up: "#161212" }
  end
  bone "shell", [0, 2, 0], parent: "body" do
    spiral = ["......", ".qqqq.", ".q..q.", ".q.qq.", ".q....", "......"]
    cube [-3, 2, -3], [6, 6, 6], "#b05fc8", decals: { east: spiral, west: spiral, up: ["..s...", "....s.", ".s....", "...s..", "s....s", "..s..."] }
  end
end

# --- Winter Wonderland ---------------------------------------------------------

model "penny_penguin", "creatures/penny_penguin", "o" => "#f0a030", "c" => "#f29bb0" do
  black = "#23262d"
  bone "body", [0, 6, 0] do
    cube [-4, 1, -3], [8, 10, 6], black,
         decals: { north: ["........", ".wwwwww.", ".wwwwww.", ".wwwwww.", ".wwwwww.",
                           ".wwwwww.", ".wwwwww.", ".wwwwww.", "..wwww..", "........"] }
  end
  bone "head", [0, 11, 0], parent: "body" do
    cube [-3, 11, -3], [6, 5, 5], black, decals: { north: ["......", ".wwww.", ".kwwk.", "cwwwwc", "......"] }
  end
  bone "beak", [0, 12, -3], parent: "head" do
    cube [-1, 12, -5], [2, 1, 2], "#f0a030"
  end
  bone "earmuffs", [0, 14, 0], parent: "head" do
    cube [-4, 13, -1], [1, 2, 2], "#e04a5a"
    cube [3, 13, -1], [1, 2, 2], "#e04a5a"
  end
  bone "leftArm", [4, 9, 0], parent: "body" do
    cube [4, 4, -1], [1, 6, 3], black
  end
  bone "rightArm", [-4, 9, 0], parent: "body" do
    cube [-5, 4, -1], [1, 6, 3], black
  end
  bone "leftLeg", [2, 1, 0], parent: "body" do
    cube [1, 0, -4], [2, 1, 3], "#f0a030"
  end
  bone "rightLeg", [-2, 1, 0], parent: "body" do
    cube [-3, 0, -4], [2, 1, 3], "#f0a030"
  end
end

model "frost_fox", "creatures/frost_fox", "i" => "#f2b8c6" do
  white = "#eef1f6"
  bone "body", [0, 6, 0] do
    cube [-3, 4, -6], [6, 5, 12], white
  end
  bone "scarf", [0, 8, -6], parent: "body" do
    cube [-4, 6, -7], [8, 2, 2], "#3a8fd8", decals: { north: ["..w..w..", "........"] }
  end
  bone "head", [0, 8, -6], parent: "body" do
    cube [-3, 6, -11], [6, 5, 5], white, decals: { north: ["......", ".k..k.", "......", "......", "......"] }
    cube [-3, 11, -9], [2, 3, 1], white, decals: { north: ["..", "ii", "ii"] }
    cube [1, 11, -9], [2, 3, 1], white, decals: { north: ["..", "ii", "ii"] }
  end
  bone "snout", [0, 7, -11], parent: "head" do
    cube [-1, 6, -13], [2, 2, 2], white, decals: { north: ["kk", ".."] }
  end
  bone "tail", [0, 7, 6], parent: "body" do
    cube [-1, 6, 6], [2, 2, 7], white, faces: { south: "#ffffff" }
  end
  bone "leg0", [-2, 4, 4], parent: "body" do
    cube [-3, 0, 3], [2, 4, 2], white
  end
  bone "leg1", [2, 4, 4], parent: "body" do
    cube [1, 0, 3], [2, 4, 2], white
  end
  bone "leg2", [-2, 4, -4], parent: "body" do
    cube [-3, 0, -5], [2, 4, 2], white
  end
  bone "leg3", [2, 4, -4], parent: "body" do
    cube [1, 0, -5], [2, 4, 2], white
  end
end

model "snowy_hare", "creatures/snowy_hare", "p" => "#f2a7b0", "i" => "#f2b8c6" do
  white = "#f7f7f2"
  bone "body", [0, 3, 0] do
    cube [-3, 1, -4], [6, 5, 8], white
  end
  bone "head", [0, 5, -4], parent: "body" do
    cube [-2, 4, -7], [4, 4, 4], white, decals: { north: ["....", "k..k", ".pp.", "...."] }
  end
  bone "ears", [0, 8, -5], parent: "head" do
    cube [-2, 8, -5], [1, 5, 1], white, decals: { north: [".", "i", "i", "i", "."] }
    cube [1, 8, -5], [1, 5, 1], white, decals: { north: [".", "i", "i", "i", "."] }
  end
  bone "tail", [0, 3, 4], parent: "body" do
    cube [-1, 3, 4], [2, 2, 1], "#ffffff"
  end
  bone "leftLeg", [2, 1, 2], parent: "body" do
    cube [1, 0, 0], [2, 1, 4], white
  end
  bone "rightLeg", [-2, 1, 2], parent: "body" do
    cube [-3, 0, 0], [2, 1, 4], white
  end
end

# --- The Forest -------------------------------------------------------------------

model "bramble_badger", "creatures/bramble_badger", "e" => "#ffffff" do
  grey = "#6b6b70"
  face = "#eeeeee"
  bone "body", [0, 4, 0] do
    cube [-4, 1, -5], [8, 6, 11], grey, faces: { down: "#3a3a3e" }
  end
  bone "apron", [0, 4, -5], parent: "body" do
    cube [-3, 1, -6], [6, 5, 1], "#7a9e3a", decals: { north: ["......", ".rrrr.", ".r..r.", ".rrrr.", "......"] }
  end
  bone "head", [0, 5, -5], parent: "body" do
    cube [-3, 2, -9], [6, 5, 4], face,
         decals: { north: [".k..k.", ".e..e.", ".k..k.", ".k..k.", "......"], up: [".k..k.", ".k..k.", ".k..k.", ".k..k."] }
  end
  bone "snout", [0, 3, -9], parent: "head" do
    cube [-1, 2, -11], [2, 2, 2], face, decals: { north: ["kk", ".."] }
  end
  bone "leg0", [-3, 1, 4], parent: "body" do
    cube [-4, 0, 3], [2, 1, 2], "#3a3a3e"
  end
  bone "leg1", [3, 1, 4], parent: "body" do
    cube [2, 0, 3], [2, 1, 2], "#3a3a3e"
  end
  bone "leg2", [-3, 1, -4], parent: "body" do
    cube [-4, 0, -5], [2, 1, 2], "#3a3a3e"
  end
  bone "leg3", [3, 1, -4], parent: "body" do
    cube [2, 0, -5], [2, 1, 2], "#3a3a3e"
  end
end

model "sunny_squirrel", "creatures/sunny_squirrel", "l" => "#f0b070" do
  orange = "#c8692a"
  bone "body", [0, 3, 0] do
    cube [-2, 1, -3], [4, 5, 5], orange, decals: { north: ["....", ".ll.", ".ll.", ".ll.", "...."] }
  end
  bone "head", [0, 6, -1], parent: "body" do
    cube [-2, 6, -4], [4, 4, 4], orange, decals: { north: ["....", "k..k", ".kk.", "...."] }
    cube [-2, 10, -2], [1, 2, 1], orange
    cube [1, 10, -2], [1, 2, 1], orange
  end
  bone "tail", [0, 3, 2], parent: "body" do
    cube [-2, 2, 2], [4, 9, 3], "#d9803a", decals: { up: ["llll", "llll", "llll"] }
  end
  bone "leftLeg", [1, 1, -1], parent: "body" do
    cube [0, 0, -3], [2, 1, 2], orange
  end
  bone "rightLeg", [-1, 1, -1], parent: "body" do
    cube [-2, 0, -3], [2, 1, 2], orange
  end
end

# --- The Ocean -------------------------------------------------------------------

model "clawdia_crab", "creatures/clawdia_crab", "w" => "#ffffff" do
  red = "#e0503a"
  bone "body", [0, 3, 0] do
    cube [-5, 1, -3], [10, 4, 6], red, faces: { up: "#ea6a50" }
  end
  bone "eyes", [0, 5, -2], parent: "body" do
    cube [-3, 5, -2], [1, 3, 1], red, decals: { north: ["k", ".", "."] }
    cube [2, 5, -2], [1, 3, 1], red, decals: { north: ["k", ".", "."] }
  end
  bone "hat", [0, 5, 0], parent: "body" do
    cube [-2, 5, -1], [4, 1, 3], "#2b3a67"
    cube [-3, 5, -3], [6, 1, 2], "#2b3a67", decals: { up: ["..yy..", "......"] }
  end
  bone "leftArm", [5, 3, -2], parent: "body" do
    cube [5, 2, -6], [3, 3, 4], red, decals: { north: ["w.w", "...", "..."] }
  end
  bone "rightArm", [-5, 3, -2], parent: "body" do
    cube [-8, 2, -6], [3, 3, 4], red, decals: { north: ["w.w", "...", "..."] }
  end
  bone "leg0", [-5, 1, 2], parent: "body" do
    cube [-7, 0, 1], [2, 1, 1], red
  end
  bone "leg1", [5, 1, 2], parent: "body" do
    cube [5, 0, 1], [2, 1, 1], red
  end
  bone "leg2", [-5, 1, 0], parent: "body" do
    cube [-7, 0, -1], [2, 1, 1], red
  end
  bone "leg3", [5, 1, 0], parent: "body" do
    cube [5, 0, -1], [2, 1, 1], red
  end
end

model "shelly_turtle", "creatures/shelly_turtle", "s" => "#8fbf5a", "p" => "#f2a7b0" do
  skin = "#7cc36a"
  bone "body", [0, 3, 0] do
    cube [-5, 2, -5], [10, 4, 10], "#3f7a3a",
         decals: { up: ["..........", ".ssss.sss.", ".s..s.s.s.", ".ssss.sss.", "..........",
                        ".sss.ssss.", ".s.s.s..s.", ".sss.ssss.", "..........", ".........."] }
    cube [-4, 1, -4], [8, 1, 8], "#e8d8a0"
  end
  bone "head", [0, 4, -5], parent: "body" do
    cube [-2, 2, -9], [4, 4, 4], skin, decals: { north: ["....", "k..k", "p..p", ".kk."] }
  end
  bone "leg0", [-4, 2, 4], parent: "body" do
    cube [-6, 0, 3], [2, 2, 3], skin
  end
  bone "leg1", [4, 2, 4], parent: "body" do
    cube [4, 0, 3], [2, 2, 3], skin
  end
  bone "leg2", [-4, 2, -4], parent: "body" do
    cube [-6, 0, -5], [2, 2, 3], skin
  end
  bone "leg3", [4, 2, -4], parent: "body" do
    cube [4, 0, -5], [2, 2, 3], skin
  end
end

model "bubbles_fish", "creatures/bubbles_fish", "s" => "#ffd23a" do
  orange = "#ff8a2a"
  bone "body", [0, 4, 0] do
    cube [-2, 1, -5], [4, 6, 9], orange,
         decals: { east: ["..s......", "..s......", "..s......", "..s......", "..s......", "..s......"],
                   west: ["......s..", "......s..", "......s..", "......s..", "......s..", "......s.."],
                   north: ["....", "k..k", "....", ".kk.", "....", "...."] }
  end
  bone "tail", [0, 4, 4], parent: "body" do
    cube [-1, 2, 4], [2, 4, 3], "#ffb04a"
  end
  bone "fin", [0, 7, 0], parent: "body" do
    cube [-1, 7, -2], [2, 2, 4], "#ffb04a"
  end
end

# --- The Savanna ------------------------------------------------------------------

model "captain_polly", "creatures/captain_polly", "y" => "#f5c542", "b" => "#3a6fd8" do
  red = "#e03a3a"
  bone "body", [0, 6, 0] do
    cube [-3, 3, -2], [6, 8, 5], red
  end
  bone "coat", [0, 6, -2], parent: "body" do
    cube [-3, 3, -3], [6, 5, 1], "#2b3a67", decals: { north: ["..y...", "......", "..y...", "......", "..y..."] }
  end
  bone "head", [0, 11, 0], parent: "body" do
    cube [-3, 11, -3], [6, 5, 5], red, decals: { north: ["......", "wk..kw", "......", "......", "......"] }
  end
  bone "beak", [0, 12, -3], parent: "head" do
    cube [-1, 11, -5], [2, 3, 2], "#f5c542", decals: { north: ["..", "..", "kk"] }
  end
  bone "captainHat", [0, 16, 0], parent: "head" do
    cube [-4, 16, -4], [8, 1, 7], "#1e2a4a"
    cube [-3, 17, -3], [6, 2, 5], "#1e2a4a", decals: { north: ["..yy..", "......"] }
  end
  bone "leftWing", [3, 10, 0], parent: "body" do
    cube [3, 4, -1], [1, 6, 4], "#3a6fd8"
  end
  bone "rightWing", [-3, 10, 0], parent: "body" do
    cube [-4, 4, -1], [1, 6, 4], "#3a6fd8"
  end
  bone "tail", [0, 4, 3], parent: "body" do
    cube [-1, 1, 3], [2, 4, 3], "#3ad86a"
  end
  bone "leftLeg", [1, 3, 0], parent: "body" do
    cube [1, 0, -1], [1, 3, 2], "#6b6b6b"
  end
  bone "rightLeg", [-1, 3, 0], parent: "body" do
    cube [-2, 0, -1], [1, 3, 2], "#6b6b6b"
  end
end

model "zuri_zebra", "creatures/zuri_zebra", "s" => "#1a1a1a", "p" => "#f2a7b0" do
  white = "#f4f4f0"
  stripes_long = ["s.s..s.s..s.", "s.s..s.s..s.", ".s.s..s.s..s", ".s.s..s.s..s", "s.s..s.s..s.", "s.s..s.s..s."]
  bone "body", [0, 9, 0] do
    cube [-3, 7, -6], [6, 6, 12], white, decals: { east: stripes_long, west: stripes_long }
  end
  bone "neck", [0, 12, -6], parent: "body" do
    cube [-2, 11, -9], [4, 6, 3], white, decals: { east: ["s.s", "...", "s.s", "...", "s.s", "..."], west: ["s.s", "...", "s.s", "...", "s.s", "..."] }
  end
  bone "head", [0, 17, -8], parent: "neck" do
    cube [-2, 14, -14], [4, 4, 6], white, decals: { north: ["....", "....", "kssk", "ssss"] }
    cube [-1, 18, -8], [2, 2, 4], "#1a1a1a"
  end
  bone "leg0", [-2, 7, 4], parent: "body" do
    cube [-3, 0, 3], [2, 7, 2], white, decals: { north: ["..", "ss", "..", "ss", "..", "..", "ss"] }
  end
  bone "leg1", [2, 7, 4], parent: "body" do
    cube [1, 0, 3], [2, 7, 2], white, decals: { north: ["..", "ss", "..", "ss", "..", "..", "ss"] }
  end
  bone "leg2", [-2, 7, -4], parent: "body" do
    cube [-3, 0, -5], [2, 7, 2], white, decals: { north: ["..", "ss", "..", "ss", "..", "..", "ss"] }
  end
  bone "leg3", [2, 7, -4], parent: "body" do
    cube [1, 0, -5], [2, 7, 2], white, decals: { north: ["..", "ss", "..", "ss", "..", "..", "ss"] }
  end
  bone "tail", [0, 12, 6], parent: "body" do
    cube [-1, 8, 6], [1, 4, 1], "#1a1a1a"
  end
end

model "gigi_giraffe", "creatures/gigi_giraffe", "s" => "#a8642a" do
  gold = "#f0c050"
  spots = ["s..s..s..s..", "..s..s..s..s", "s..s..s..s..", "..s..s..s..s", "s..s..s..s.."]
  bone "body", [0, 13, 0] do
    cube [-3, 11, -6], [6, 5, 12], gold, decals: { east: spots, west: spots, up: ["s..s..", "..s..s"] * 6 }
  end
  bone "neck", [0, 16, -5], parent: "body" do
    cube [-1, 16, -7], [3, 14, 3], gold, decals: { east: ["s..", "..s", "...", "s..", "..s", "...", "s..", "..s", "...", "s..", "..s", "...", "s..", "..s"] }
  end
  bone "head", [0, 30, -6], parent: "neck" do
    cube [-2, 28, -12], [5, 4, 6], gold, decals: { north: [".....", "k...k", ".....", ".ss.."] }
    cube [-1, 32, -8], [1, 2, 1], "#a8642a"
    cube [1, 32, -8], [1, 2, 1], "#a8642a"
  end
  bone "leg0", [-2, 11, 4], parent: "body" do
    cube [-3, 0, 3], [2, 11, 2], gold
  end
  bone "leg1", [2, 11, 4], parent: "body" do
    cube [1, 0, 3], [2, 11, 2], gold
  end
  bone "leg2", [-2, 11, -4], parent: "body" do
    cube [-3, 0, -5], [2, 11, 2], gold
  end
  bone "leg3", [2, 11, -4], parent: "body" do
    cube [1, 0, -5], [2, 11, 2], gold
  end
  bone "tail", [0, 15, 6], parent: "body" do
    cube [0, 10, 6], [1, 5, 1], "#a8642a"
  end
end

# --- Quest friends ----------------------------------------------------------------

model "mama_duck", "creatures/mama_duck", "o" => "#f0a030", "b" => "#7fb2e6" do
  white = "#f7f7f2"
  bone "body", [0, 3, 0] do
    cube [-3, 1, -4], [6, 5, 8], white
  end
  bone "head", [0, 6, -3], parent: "body" do
    cube [-2, 6, -5], [4, 4, 4], white, decals: { north: ["....", "k..k", "....", "...."] }
  end
  bone "bonnet", [0, 10, -3], parent: "head" do
    cube [-2, 10, -5], [4, 1, 4], "#7fb2e6"
    cube [-3, 9, -3], [6, 1, 1], "#7fb2e6"
  end
  bone "beak", [0, 7, -5], parent: "head" do
    cube [-1, 7, -7], [2, 1, 2], "#f0a030"
  end
  bone "tail", [0, 4, 4], parent: "body" do
    cube [-1, 4, 4], [2, 2, 2], white
  end
  bone "leftWing", [3, 5, 0], parent: "body" do
    cube [3, 2, -2], [1, 3, 5], "#e6e6e0"
  end
  bone "rightWing", [-3, 5, 0], parent: "body" do
    cube [-4, 2, -2], [1, 3, 5], "#e6e6e0"
  end
  bone "leftLeg", [1, 1, 0], parent: "body" do
    cube [1, 0, -1], [1, 1, 2], "#f0a030"
  end
  bone "rightLeg", [-1, 1, 0], parent: "body" do
    cube [-2, 0, -1], [1, 1, 2], "#f0a030"
  end
end

model "dot_duckling", "creatures/dot_duckling" do
  yellow = "#ffe14a"
  bone "body", [0, 2, 0] do
    cube [-2, 1, -2], [4, 3, 4], yellow
  end
  bone "head", [0, 4, -1], parent: "body" do
    cube [-2, 4, -3], [4, 3, 3], yellow, decals: { north: ["....", "k..k", "...."] }
  end
  bone "beak", [0, 5, -3], parent: "head" do
    cube [-1, 5, -4], [2, 1, 1], "#f0a030"
  end
  bone "leftLeg", [1, 1, 0], parent: "body" do
    cube [0, 0, -1], [1, 1, 1], "#f0a030"
  end
  bone "rightLeg", [-1, 1, 0], parent: "body" do
    cube [-1, 0, -1], [1, 1, 1], "#f0a030"
  end
end

# --- Hats (built for an 8-wide head, sitting at y = 0) ---------------------

model "miner_helmet", "hats/miner_helmet", "l" => "#fffbd0" do
  bone "hat", [0, 0, 0] do
    cube [-4, 0, -4], [8, 2, 8], "#f2c230"
    cube [-3, 2, -3], [6, 1, 6], "#f2c230"
    cube [-1, 1, -5], [2, 2, 1], "#8a8a8a", decals: { north: ["ll", "ll"] }
  end
end

model "top_hat", "hats/top_hat" do
  bone "hat", [0, 0, 0] do
    cube [-5, 0, -5], [10, 1, 10], "#222222"
    band = ["......"] * 5 + ["rrrrrr", "......"]
    cube [-3, 1, -3], [6, 7, 6], "#2a2a2a", decals: { north: band, south: band, east: band, west: band }
  end
end

model "party_hat", "hats/party_hat", "d" => "#7fd8ff" do
  pink = "#ff6fb5"
  bone "hat", [0, 0, 0] do
    cube [-3, 0, -3], [6, 2, 6], pink, decals: { north: ["d..d..", "...d.d"], south: ["d..d..", "...d.d"] }
    cube [-2, 2, -2], [4, 2, 4], pink, decals: { north: [".d..", "..d."], south: [".d..", "..d."] }
    cube [-1, 4, -1], [2, 2, 2], pink
    cube [-1, 6, -1], [2, 1, 2], "#ffffff"
  end
end

model "propeller_cap", "hats/propeller_cap" do
  bone "hat", [0, 0, 0] do
    quarters = ["rrrrbbbb"] * 2
    cube [-4, 0, -4], [8, 2, 8], "#d83a3a", decals: { north: quarters, south: quarters }
    cube [-4, 0, -6], [8, 1, 2], "#3a6fd8"
    cube [-1, 2, -1], [2, 1, 2], "#f5c542"
  end
  bone "propeller", [0, 3, 0], parent: "hat" do
    cube [-5, 3, -1], [10, 1, 2], "#f5c542", decals: { up: ["rr......bb", "rr......bb"] }
  end
end

model "crown", "hats/crown", "e" => "#3ad86a" do
  gold = "#f5c542"
  bone "hat", [0, 0, 0] do
    gems = [".r..b.e.", "........"]
    cube [-4, 0, -4], [8, 2, 8], gold, decals: { north: gems, south: gems, east: gems, west: gems }
    [[-4, -4], [2, -4], [-4, 2], [2, 2]].each { |x, z| cube [x, 2, z], [2, 2, 2], gold }
    cube [-1, 2, -4], [2, 1, 1], gold
    cube [-1, 2, 3], [2, 1, 1], gold
  end
end

# One-of-a-kind hats: quest rewards, not sold in the shop ("shop": false in hat.json).

model "pirate_hat", "hats/pirate_hat" do
  skull = ["......", "..ww..", ".wkkw.", "..ww.."]
  bone "hat", [0, 0, 0] do
    cube [-5, 0, -4], [10, 1, 8], "#1a1a1a"
    cube [-3, 1, -3], [6, 4, 6], "#222222", decals: { north: skull }
    cube [-5, 1, -4], [1, 2, 8], "#1a1a1a"
    cube [4, 1, -4], [1, 2, 8], "#1a1a1a"
  end
end

model "flower_crown", "hats/flower_crown", "c" => "#ffd933" do
  green = "#4caf50"
  bone "hat", [0, 0, 0] do
    cube [-4, 0, -4], [8, 1, 1], green
    cube [-4, 0, 3], [8, 1, 1], green
    cube [-4, 0, -3], [1, 1, 6], green
    cube [3, 0, -3], [1, 1, 6], green
    { [-3, -5] => "#ff80b3", [1, -5] => "#ffffff", [-5, -1] => "#b399ff", [3, 1] => "#ff80b3", [-1, 3] => "#ffd933", [-5, 2] => "#ffffff", [3, -3] => "#b399ff" }.each do |(x, z), col|
      cube [x, 0, z], [2, 2, 2], col, faces: { up: col }, decals: { up: ["..", ".c"] }
    end
  end
end

model "hard_hat", "hats/hard_hat" do
  orange = "#ff9a1f"
  bone "hat", [0, 0, 0] do
    cube [-4, 0, -4], [8, 2, 8], orange, decals: { north: ["..ww..ww", "........"] }
    cube [-3, 2, -3], [6, 1, 6], orange
    cube [-4, 0, -6], [8, 1, 2], orange
    cube [-1, 2, -4], [2, 2, 8], "#ffb04a"
  end
end

model "chef_hat", "hats/chef_hat" do
  bone "hat", [0, 0, 0] do
    cube [-3, 0, -3], [6, 2, 6], "#f4f4f4"
    cube [-4, 2, -4], [8, 4, 8], "#ffffff"
    cube [-3, 6, -3], [6, 1, 6], "#ffffff"
  end
end

# --- Items ----------------------------------------------------------------------

model "acorn", "items/acorn" do
  bone "acorn", [0, 0, 0] do
    cube [-2, 0, -2], [4, 3, 4], "#c08040"
    cube [-2, 3, -2], [4, 2, 4], "#6b4423"
    cube [-1, 5, -1], [1, 1, 1], "#4a2e17"
  end
end

model "mushroom", "items/mushroom" do
  dots = ["......", ".w..w.", "......", "...w..", ".w....", "....w."]
  bone "mushroom", [0, 0, 0] do
    cube [-1, 0, -1], [2, 3, 2], "#f1e6cf"
    cube [-3, 3, -3], [6, 2, 6], "#d8403a", decals: { up: dots, north: ["w..w..", "......"] }
  end
end

model "mitten", "items/mitten" do
  bone "mitten", [0, 0, 0] do
    cuff = ["...", "...", "...", "www"]
    cube [-2, 0, 0], [3, 4, 1], "#e04a5a", decals: { north: cuff, south: cuff }
    cube [1, 2, 0], [1, 2, 1], "#e04a5a"
  end
end

model "berry", "items/berry" do
  bone "berry", [0, 0, 0] do
    cube [-2, 0, -1], [2, 2, 2], "#4a5fd8"
    cube [0, 0, -1], [2, 2, 2], "#3f52c4"
    cube [-1, 2, -1], [2, 2, 2], "#5a6ee6"
    cube [0, 4, -1], [1, 1, 1], "#4caf50"
  end
end

model "pearl", "items/pearl" do
  bone "pearl", [0, 0, 0] do
    cube [-3, 0, -3], [6, 1, 6], "#c48ab0"
    cube [-2, 1, -2], [4, 3, 4], "#f6f0ff", faces: { up: "#ffffff" }
  end
end

model "stripe", "items/stripe" do
  bone "stripe", [0, 0, 0] do
    cube [-1, 0, -1], [2, 8, 2], "#1a1a1a"
  end
end

model "plank", "items/plank", "-" => "#8a5a30" do
  bone "plank", [0, 0, 0] do
    cube [-4, 0, -1], [8, 1, 2], "#a87442", decals: { up: ["..--....", "......--"] }
  end
end

model "doubloon", "items/doubloon", "d" => "#c9951f" do
  face = ["_dddd_", "dyyyyd", "dydddd", "dyyyyd", "ddddyd", "dyyyyd", "_dddd_"]
  bone "doubloon", [0, 0, 0] do
    cube [-3, 0, 0], [6, 7, 1], "#f5c542", decals: { north: face, south: face }
  end
end

model "coin", "items/coin", "d" => "#c9951f", "Y" => "#ffe68a" do
  face = [".dddd.", "dyyyyd", "dyYYyd", "dyYYyd", "dyyyyd", ".dddd."].map { |r| r.tr(".", "_") }
  bone "coin", [0, 0, 0] do
    cube [-3, 0, 0], [6, 6, 1], "#f5c542", decals: { north: face, south: face }
  end
end

wanted = ARGV
selected = MODELS.select { |m| wanted.empty? || wanted.any? { |w| m.id.include?(w) } }
puts "Building #{selected.size} model(s):"
selected.each(&:build!)
