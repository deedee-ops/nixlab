import { stop } from "./supersonic";

export default async function Command() {
  await stop();
}
