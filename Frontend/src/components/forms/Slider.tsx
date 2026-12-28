import type { ComponentPropsWithoutRef, CSSProperties } from "react";
import { useFieldDescription } from "./fieldDescription";

type SliderProps = Omit<ComponentPropsWithoutRef<"input">, "type" | "min" | "max" | "value"> & {
  min: number;
  max: number;
  value: number;
};

export function Slider({ min, max, value, className, style, ...props }: SliderProps) {
  const description = useFieldDescription(props["aria-describedby"]);
  const progress = (value - min) / (max - min);
  return (
    <input
      {...props}
      aria-describedby={description}
      type="range"
      className={`astrid-slider ${className ?? ""}`}
      min={min}
      max={max}
      value={value}
      style={{ ...style, "--slider-fill": `${progress * 100}%` } as CSSProperties}
    />
  );
}
