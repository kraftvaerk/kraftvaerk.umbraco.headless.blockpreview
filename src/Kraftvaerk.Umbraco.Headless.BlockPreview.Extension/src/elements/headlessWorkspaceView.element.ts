import { UMB_PROPERTY_DATASET_CONTEXT } from '@umbraco-cms/backoffice/property';
import { UmbLitElement } from '@umbraco-cms/backoffice/lit-element';
import { html, css } from 'lit';
import { customElement, state } from 'lit/decorators.js';
import { HeadlessPreviewToggleModel } from '../blockpreview-api';
import { createBlockPreviewClient } from '../api-client.js';
import { UMB_AUTH_CONTEXT } from '@umbraco-cms/backoffice/auth';

const elementName = 'umb-headless-preview-workspace-view';

@customElement(elementName)
export class HeadlessWorkspaceViewElement extends UmbLitElement {
  @state()
  private model: HeadlessPreviewToggleModel = {
    id: '',
    enabled: false,
    enabledNested: false,
    enabledList: false,
    enabledGrid: false,
    enabledRTE: false,
    advancedSettings: '',
  };

  static styles = [
    css`
      :host {
        display: grid;
        grid-template-columns: repeat(auto-fill, minmax(600px, 1fr));
        gap: var(--uui-size-layout-1);
        margin: var(--uui-size-layout-1);
        padding-bottom: var(--uui-size-layout-1);
      }
    `,
  ];

  constructor() {
    super();

    this.consumeContext(UMB_PROPERTY_DATASET_CONTEXT, async (propertyDatasetContext) => {
      const id = propertyDatasetContext?.getUnique();
      if (id) {
        this.model.id = id;
        await this.loadInitialState();
      }
    });
  }

  private async loadInitialState() {
    try {
      this.consumeContext(UMB_AUTH_CONTEXT, async (authContext) => {
        const client = createBlockPreviewClient(authContext);

        const response = await client.kraftvaerkUmbracoHeadlessBlockpreviewApiV1.getApiV1KraftvaerkUmbracoHeadlessBlockpreview({
          id: this.model.id,
        });

        this.model =  {
          ...this.model,
          ...response
        }
      });
      
    } catch (err) {
      console.error('Error while fetching preview state', err);
    }
  }

  private async updateModel(partial: Partial<HeadlessPreviewToggleModel>) {
    this.model = { ...this.model, ...partial };

    this.consumeContext(UMB_AUTH_CONTEXT, async (authContext) => {
      const client = createBlockPreviewClient(authContext);

      await client.kraftvaerkUmbracoHeadlessBlockpreviewApiV1.putApiV1KraftvaerkUmbracoHeadlessBlockpreview({
        requestBody: this.model,
      });

    });
  }

  private handleMainToggle(e: Event) {
    const enabled = (e.target as HTMLInputElement).checked;
    this.updateModel({
      enabled,
      enabledList: enabled,
      enabledGrid: enabled,
      enabledRTE: enabled,
    });
  }

  private handleSubToggle(key: 'enabledList' | 'enabledGrid' | 'enabledRTE') {
    return (e: Event) => {
      const value = (e.target as HTMLInputElement).checked;
      this.updateModel({ [key]: value } as Partial<HeadlessPreviewToggleModel>);
    };
  }

  private handleNestedToggle(e: Event) {
    const enabledNested = (e.target as HTMLInputElement).checked;
    this.updateModel({ enabledNested });
  }
/*
  private handleAdvancedSettingsChange(e: Event) {
    const advancedSettings = (e.target as HTMLTextAreaElement).value;
    this.updateModel({ advancedSettings });
  }
*/
  render() {
    return html`
      <uui-box headline="Workspace View">
        <umb-property-layout label="Enabled" description="Show a live preview of this block in the backoffice. Turning this on or off also sets the three options below.">
          <uui-toggle
            slot="editor"
            label="Headless Block Preview"
            .checked=${this.model.enabled}
            @change=${this.handleMainToggle}>
          </uui-toggle>
        </umb-property-layout>

        <umb-property-layout label="Enabled for Block List" description="Preview this block when it is used in a Block List.">
          <uui-toggle
            slot="editor"
            label="Enable for List"
            .checked=${this.model.enabledList}
            ?disabled=${!this.model.enabled}
            @change=${this.handleSubToggle('enabledList')}>
          </uui-toggle>
        </umb-property-layout>

        <umb-property-layout label="Enabled for Block Grid" description="Preview this block when it is used in a Block Grid.">
          <uui-toggle
            slot="editor"
            label="Enable for Grid"
            .checked=${this.model.enabledGrid}
            ?disabled=${!this.model.enabled}
            @change=${this.handleSubToggle('enabledGrid')}>
          </uui-toggle>
        </umb-property-layout>

        <umb-property-layout label="Enabled for Rich Text Editor" description="Preview this block when it is used inside a Rich Text Editor.">
          <uui-toggle
            slot="editor"
            label="Enable for RTE"
            .checked=${this.model.enabledRTE}
            ?disabled=${!this.model.enabled}
            @change=${this.handleSubToggle('enabledRTE')}>
          </uui-toggle>
        </umb-property-layout>
      </uui-box>

      <uui-box headline="Advanced Settings">
        <umb-property-layout label="Enable Nested Preview" description="Also preview this block when it is placed inside another block's preview. Applies on top of the editor options above.">
          <uui-toggle
            slot="editor"
            label="Enable Nested Blocks"
            .checked=${this.model.enabledNested}
            @change=${this.handleNestedToggle}>
          </uui-toggle>
        </umb-property-layout>
      </uui-box>
    `;
  }
}
