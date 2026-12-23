// Bun embeds Handlebars templates imported with { type: "text" } as strings.
declare module "*.hbs" {
	const source: string;
	export default source;
}
