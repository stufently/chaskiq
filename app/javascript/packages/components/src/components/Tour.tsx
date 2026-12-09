import React, { Component } from 'react';
import styled from '@emotion/styled';
import { withRouter } from 'react-router-dom';
import { connect } from 'react-redux';
import { directUpload } from './fileUploader'; // '../shared/fileUploader'
//import DraftRenderer from './textEditor/draftRenderer';
import { Renderer } from 'dante3/package/esm';

import theme from './textEditor/theme';
import { DeleteForeverRounded, PlusIcon } from './icons';
import Button from './Button';
import tw from 'twin.macro';

import graphql from '@chaskiq/store/src/graphql/client';

import {
  UPDATE_CAMPAIGN,
  CREATE_URL_UPLOAD,
  CREATE_DIRECT_UPLOAD,
} from '@chaskiq/store/src/graphql/mutations';

declare global {
  interface Window {
    __CHILD_WINDOW_HANDLE_2: any;
    TourManagerMethods: any;
    TourManagerEnabled: any;
  }
}

// INTERNAL APP TOUR
const StepContainer = styled.div`
  display: flex;
  flex-direction: row;
  align-items: center;
  justify-content: flex-start;
  flex: 0 0 auto;
  min-width: 0;
  min-height: 0;
`;
const ConnectorStep = styled.div`
  width: 60px;
  heigth: 60px;
  border: 1px solid #ccc;
`;

const StepBody = styled.div`
  max-height: 148px;
  overflow: hidden;
  max-width: 140px;
  position: relative;

  ${tw`bg-white dark:bg-black border rounded-md shadow-md p-4`}

  .MuiIconButton-root {
    position: absolute;
    top: -7px;
    right: -7px;
  }
`;

const StepHeader = styled.div`
  padding: 16px 24px;
`;

const StepMessage = styled.div`
  .contentWrap {
    &:before {
      content: '';
      width: 100%;
      height: 100%;
      position: absolute;
      left: 0;
      top: 31px;
      /*background: linear-gradient(transparent 57px, white);*/
    }
  }
`;
const StepsContainer = styled.div`
  ${tw`flex overflow-scroll py-10`}
`;

const Body = styled.div`
  display: flex;
  align-items: center;
  justify-content: center;
`;

const NewStepContainer = styled.div`
  min-width: 205px;
  height: 100px;
  ${tw`px-2
      self-center
      rounded-lg 
      bg-gray-100 
      dark:bg-black
      text-xl 
      font-light 
      uppercase 
      shadow`}
`;

const NewStepBody = styled.div`
  position: relative;
  display: flex;
  align-items: center;
  justify-content: center;
  height: 100%;
`;

window.__CHILD_WINDOW_HANDLE_2 = null;

// Only the fields of the CreateDirectUpload mutation, for the file that
// was actually sent with the message.
function uploadInput(file, input) {
  if (!(file instanceof Blob) || !input || typeof input !== 'object') {
    return null;
  }
  const { filename, contentType, checksum, byteSize } = input;
  if (
    typeof filename !== 'string' ||
    typeof contentType !== 'string' ||
    typeof checksum !== 'string' ||
    !Number.isInteger(byteSize) ||
    byteSize !== file.size
  ) {
    return null;
  }
  return { filename, contentType, checksum, byteSize };
}

function isHttpUrl(value) {
  if (typeof value !== 'string') return false;
  try {
    const url = new URL(value);
    return url.protocol === 'http:' || url.protocol === 'https:';
  } catch (_e) {
    return false;
  }
}

type TourManagerProps = {
  data: any;
  updateData: any;
  app: any;
};
type TourManagerState = {
  enabledTour: boolean;
};

class TourManager extends Component<TourManagerProps, TourManagerState> {
  state = {
    enabledTour: false,
  };

  // The tour editor talks only to the popup it opened on the tour's site:
  // messages from any other window or origin are ignored, and replies go
  // only to that origin.
  tourOrigin() {
    try {
      const url = new URL(this.props.data.url, window.location.href);
      if (url.protocol !== 'http:' && url.protocol !== 'https:') return null;
      return url.origin;
    } catch (_e) {
      return null;
    }
  }

  // `target`: the popup that asked (an upload reply is dropped if the agent
  // has opened another popup meanwhile).
  postToTourWindow(message, target = window.__CHILD_WINDOW_HANDLE_2) {
    const origin = this.tourOrigin();
    const handle = window.__CHILD_WINDOW_HANDLE_2;
    if (!origin || !handle || handle !== target) return;
    handle.postMessage(message, origin);
  }

  isTourWindowMessage(e) {
    const handle = window.__CHILD_WINDOW_HANDLE_2;
    if (!handle || e.source !== handle) return false;
    const origin = this.tourOrigin();
    if (!origin || e.origin !== origin) return false;
    return !!e.data && typeof e.data === 'object';
  }

  handleMessage(e) {
    if (!this.isTourWindowMessage(e)) return;

    if (e.data.type === 'ENABLE_MANAGER_TOUR') {
      this.postToTourWindow({
        tour: this.props.data,
        tourManagerEnabled: true,
      });
    }

    if (e.data.type === 'GET_TOUR') {
      this.postToTourWindow({
        type: 'GET_TOUR',
        data: this.props.data,
      });
    }

    if (e.data.type === 'SAVE_TOUR' && Array.isArray(e.data.steps)) {
      this.updateData(e.data.steps, () => {
        this.postToTourWindow({
          type: 'GET_TOUR',
          data: this.props.data,
        });
      });
    }

    if (e.data.type === 'UPLOAD_IMAGE') {
      const input = uploadInput(e.data.file, e.data.input);
      if (input) this.handleDirectUpload(e.data.file, input, e.source);
    }

    if (e.data.type === 'URL_IMAGE' && isHttpUrl(e.data.file)) {
      this.handleUrlUpload(e.data.file, e.source);
    }
  }

  tour_events = this.handleMessage.bind(this);

  componentDidMount() {
    window.TourManagerEnabled = () => {
      return this.state.enabledTour; // alert("oaoaoaoa")
    };

    window.TourManagerMethods = {
      update: this.updateData,
      getSteps: () => this.props.data.steps,
    };

    // events received from child window & pingback
    window.addEventListener('message', this.tour_events, false);
  }

  componentWillUnmount() {
    window.TourManagerEnabled = null;
    window.TourManagerMethods = null;
    window.removeEventListener('message', this.tour_events);
    window.__CHILD_WINDOW_HANDLE_2 && window.__CHILD_WINDOW_HANDLE_2.close();
  }

  updateData = (data, cb) => {
    const params = {
      appKey: this.props.app.key,
      id: this.props.data.id,
      campaignParams: {
        steps: data,
      },
    };

    graphql(UPDATE_CAMPAIGN, params, {
      success: (data) => {
        this.props.updateData(data.campaignUpdate.campaign, null);
        if (cb) cb();
        // this.setState({ status: "saved" })
      },
      error: () => {},
    });
  };

  handleUrlUpload = (url, target) => {
    graphql(
      CREATE_URL_UPLOAD,
      { url: url },
      {
        success: (data) => {
          const { signedBlobId, headers, url, serviceUrl } =
            data.createUrlUpload.directUpload;
          // imageBlock.uploadCompleted(serviceUrl)
          // this.props.uploadHandler({signedBlobId, headers, url, serviceUrl, imageBlock})
          // this.setDisabled(false)
          this.postToTourWindow(
            {
              type: 'URL_UPLOAD_COMPLETED',
              data: { signedBlobId, headers, url, serviceUrl },
            },
            target
          );
        },
        error: () => {},
      }
    );
  };

  handleDirectUpload = (file, input, target) => {
    graphql(CREATE_DIRECT_UPLOAD, input, {
      success: (data) => {
        const { signedBlobId, headers, url, serviceUrl } =
          data.createDirectUpload.directUpload;
        console.log('DRECT', signedBlobId, headers, url, serviceUrl);
        directUpload(url, JSON.parse(headers), file).then(() => {
          this.postToTourWindow(
            {
              type: 'UPLOAD_COMPLETED',
              data: { signedBlobId, headers, url, serviceUrl },
            },
            target
          );

          // this.setDisabled(false)
          // imageBlock.uploadCompleted(serviceUrl)
          // this.props.uploadHandler({signedBlobId, headers, url, serviceUrl, imageBlock})
        });
      },
      error: (error) => {
        //this.setDisabled(false);
        console.log('error on signing blob', error);
      },
    });
  };

  openTourManager = () => {
    this.setState(
      {
        enabledTour: true,
      },
      () => {
        const options =
          'directories=no,titlebar=no,toolbar=no,location=no,status=no,menubar=no,scrollbars=no,resizable=no,width=700,height=500,left=200,top=100';
        window.__CHILD_WINDOW_HANDLE_2 = window.open(
          `${this.props.data.url}`,
          'win',
          options
        );
        // '_blank' )

        /* setTimeout(() => {
        __CHILD_WINDOW_HANDLE_2.postMessage(
          {tour: this.props.data, tourManagerEnabled: true},
          "*"
        );

      }, 8000); */

        /* var winFeature =
        'location=no,toolbar=no,menubar=no,scrollbars=yes,resizable=yes';
      open(`/tester/${this.props.app.key}`, 'null', winFeature) */
        // open(`/tester/${this.props.app.key}`)
        // open(`${this.props.data.url}`)
      }
    );
  };

  render() {
    return (
      <Body>
        <StepsContainer>
          {this.props.data.steps &&
            this.props.data.steps.map((o) => {
              return (
                <TourStep step={o} key={o.target}>
                  {/*removeItem={this.removeItem}
                  //enableEditMode={this.enableEditMode}
                  >*/}
                </TourStep>
              );
            })}

          <NewTourStep openTourManager={this.openTourManager}></NewTourStep>
        </StepsContainer>
      </Body>
    );
  }
}

type NewTourStepProps = {
  openTourManager?: any;
};
class NewTourStep extends Component<NewTourStepProps> {
  enableSelection = (e) => {
    e.preventDefault();
    this.props.openTourManager();
  };

  render() {
    return (
      <NewStepContainer>
        <NewStepBody>
          <Button
            onClick={this.enableSelection}
            className="border h-12 w-12 flex justify-center items-center text-black dark:text-white"
            variant={'icon'}
          >
            <PlusIcon />
          </Button>
        </NewStepBody>
      </NewStepContainer>
    );
  }
}

type TourProps = {
  step?: any;
};
class TourStep extends Component<TourProps> {
  removeItem = (e) => {
    e.preventDefault();
  };

  enableEditMode = (e) => {
    e.preventDefault();
  };

  render() {
    console.log(this.props.step.serialized_content);
    return (
      <StepContainer onClick={this.enableEditMode}>
        <StepBody>
          <Button variant={'icon'} onClick={this.removeItem}>
            <DeleteForeverRounded />
          </Button>

          <StepHeader></StepHeader>

          <StepMessage>
            <div className="contentWrap">
              {this.props.step.serialized_content && (
                <Renderer
                  theme={theme}
                  raw={JSON.parse(this.props.step.serialized_content)}
                />
              )}
            </div>
          </StepMessage>
        </StepBody>
        <ConnectorStep />
      </StepContainer>
    );
  }
}

function mapStateToProps(state) {
  const { auth, app } = state;
  const { loading, isAuthenticated } = auth;

  return {
    app,
    loading,
    isAuthenticated,
  };
}

export default withRouter(connect(mapStateToProps)(TourManager));
